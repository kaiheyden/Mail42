//! Startseite: Begrüßung, ein Satz und frei anordenbare Kacheln. Ohne eigene Auswahl
//! bleibt sie bewusst ruhig: eine Liste „Das braucht dich“ und drei kleine Zähler.
//! Alles aus festen Regeln, ohne KI.

use std::collections::HashSet;

use chrono::Local;

use crate::error::Result;
use crate::format;
use crate::model::{HomeCard, HomeChoice, HomeLayoutItem, HomeScreen, HomeSize, HomeWidget};
use crate::settings::AppSettings;
use crate::store::{MessageFilter, MsgRow, Store};

const DAY: i64 = 86_400;

fn sender(m: &MsgRow) -> String {
    if m.from_name.is_empty() {
        m.from_email.clone()
    } else {
        m.from_name.clone()
    }
}

/// Wichtig: markiert, oder ungelesen von jemandem, dem man schon geschrieben hat.
pub(crate) fn important(store: &Store) -> Result<Vec<MsgRow>> {
    let known = store.sent_recipients()?;
    let since = chrono::Utc::now().timestamp() - 3 * DAY;
    Ok(store
        .list(&MessageFilter::AllInboxes, None, 400)?
        .into_iter()
        .filter(|m| m.date >= since && !m.is_newsletter)
        .filter(|m| m.flagged || (!m.seen && known.contains(&m.from_email)))
        .collect())
}

/// Braucht deine Antwort: Mails von Kontakten der letzten 14 Tage, noch nicht beantwortet.
pub(crate) fn needs_reply(store: &Store) -> Result<Vec<MsgRow>> {
    let known = store.sent_recipients()?;
    let own: HashSet<String> = store.own_addresses()?;
    let since = chrono::Utc::now().timestamp() - 14 * DAY;
    Ok(store
        .list(&MessageFilter::AllInboxes, None, 600)?
        .into_iter()
        .filter(|m| m.date >= since && !m.answered && !m.is_newsletter)
        .filter(|m| known.contains(&m.from_email) && !own.contains(&m.from_email))
        .collect())
}

/// Wartet auf andere: eigene Mails der letzten 14 Tage, auf die noch niemand geantwortet hat.
/// Pro Empfänger nur die neueste.
pub(crate) fn awaiting(store: &Store) -> Result<Vec<MsgRow>> {
    let since = chrono::Utc::now().timestamp() - 14 * DAY;
    let inbox = store.list(&MessageFilter::AllInboxes, None, 1000)?;
    let own: HashSet<String> = store.own_addresses()?;
    let mut seen_recipients = HashSet::new();
    let mut out = vec![];
    for m in store.list(&MessageFilter::Sent, None, 300)? {
        if m.date < since {
            break; // neueste zuerst
        }
        let recipients: Vec<String> = m
            .to_list
            .split(',')
            .map(|e| e.trim().to_lowercase())
            .filter(|e| !e.is_empty() && !own.contains(e))
            .collect();
        if recipients.is_empty() {
            continue;
        }
        // Alle Empfänger merken (kein Abbruch beim ersten neuen).
        let mut fresh = false;
        for r in &recipients {
            fresh |= seen_recipients.insert(r.clone());
        }
        let replied = inbox
            .iter()
            .any(|i| i.date > m.date && recipients.contains(&i.from_email.to_lowercase()));
        if fresh && !replied {
            out.push(m);
        }
    }
    Ok(out)
}

pub(crate) fn invoices(store: &Store) -> Result<Vec<MsgRow>> {
    let since = chrono::Utc::now().timestamp() - 30 * DAY;
    Ok(store
        .list(&MessageFilter::Invoices, None, 200)?
        .into_iter()
        .filter(|m| m.date >= since)
        .collect())
}

pub(crate) fn invites(store: &Store) -> Result<Vec<MsgRow>> {
    let since = chrono::Utc::now().timestamp() - 30 * DAY;
    Ok(store
        .list(&MessageFilter::Invites, None, 100)?
        .into_iter()
        .filter(|m| m.date >= since)
        .collect())
}

fn cards(rows: &[MsgRow], now: chrono::DateTime<Local>, sent: bool, max: usize) -> Vec<HomeCard> {
    rows.iter()
        .take(max)
        .map(|m| HomeCard {
            message_id: m.id,
            sender: if sent {
                format!("An {}", m.to_list.split(',').next().unwrap_or("").trim())
            } else {
                sender(m)
            },
            time: format::list_date(m.date, now),
            title: if m.subject.is_empty() {
                "(Kein Betreff)".into()
            } else {
                m.subject.clone()
            },
            line: m.preview.chars().take(140).collect(),
        })
        .collect()
}

fn plural(n: usize, one: &str, many: &str) -> String {
    if n == 1 {
        format!("1 {one}")
    } else {
        format!("{n} {many}")
    }
}

/// Der Tag in einem Satz. Entsteht aus festen Regeln, nicht aus einer KI.
fn brief(reply: usize, unread: usize) -> String {
    match (reply, unread) {
        (0, 0) => "Alles ruhig. Niemand wartet auf dich.".into(),
        (0, n) => format!(
            "Niemand wartet auf dich. {} im Eingang.",
            plural(n, "ungelesene Mail", "ungelesene Mails")
        ),
        (1, _) => "1 Mail braucht deine Antwort.".into(),
        (n, _) => format!("{n} Mails brauchen deine Antwort."),
    }
}

/// Alle Kacheln, die es gibt: Art, Titel, Postfach, Text wenn leer.
const KINDS: [(&str, &str, &str, &str); 8] = [
    (
        "reply",
        "Das braucht dich",
        "smart:reply",
        "Hier ist gerade nichts zu tun.",
    ),
    ("unread", "Ungelesen", "unread", "Alles gelesen."),
    (
        "waiting",
        "Warten auf Antwort",
        "smart:waiting",
        "Du wartest auf niemanden.",
    ),
    ("flagged", "Markiert", "flagged", "Nichts markiert."),
    (
        "important",
        "Wichtig heute",
        "smart:important",
        "Heute nichts Dringendes.",
    ),
    (
        "invoices",
        "Rechnungen und Belege",
        "smart:invoices",
        "Keine neuen Rechnungen.",
    ),
    (
        "invites",
        "Termine und Einladungen",
        "smart:invites",
        "Keine neuen Einladungen.",
    ),
    (
        "newsletters",
        "Newsletter",
        "smart:newsletters",
        "Keine Newsletter.",
    ),
];

const LAYOUT_KEY: &str = "home_layout";

pub(crate) fn default_layout() -> Vec<HomeLayoutItem> {
    let item = |kind: &str, size| HomeLayoutItem {
        kind: kind.into(),
        size,
    };
    vec![
        item("reply", HomeSize::Large),
        item("unread", HomeSize::Small),
        item("waiting", HomeSize::Small),
        item("flagged", HomeSize::Small),
    ]
}

fn size_name(size: HomeSize) -> &'static str {
    match size {
        HomeSize::Small => "small",
        HomeSize::Medium => "medium",
        HomeSize::Large => "large",
    }
}

/// Die gespeicherte Anordnung; unbekannte oder doppelte Einträge fallen weg.
pub(crate) fn layout(store: &Store) -> Vec<HomeLayoutItem> {
    let Some(saved) = store.setting(LAYOUT_KEY) else {
        return default_layout();
    };
    let mut out: Vec<HomeLayoutItem> = vec![];
    for part in saved.split(',') {
        let (kind, size) = part.split_once(':').unwrap_or((part, "small"));
        let known = KINDS.iter().any(|k| k.0 == kind);
        if !known || out.iter().any(|i| i.kind == kind) {
            continue;
        }
        out.push(HomeLayoutItem {
            kind: kind.into(),
            size: match size {
                "large" => HomeSize::Large,
                "medium" => HomeSize::Medium,
                _ => HomeSize::Small,
            },
        });
    }
    out
}

pub(crate) fn save_layout(store: &Store, items: &[HomeLayoutItem]) -> Result<()> {
    let mut seen = HashSet::new();
    let text = items
        .iter()
        .filter(|i| KINDS.iter().any(|k| k.0 == i.kind) && seen.insert(i.kind.clone()))
        .map(|i| format!("{}:{}", i.kind, size_name(i.size)))
        .collect::<Vec<_>>()
        .join(",");
    store.set_setting(LAYOUT_KEY, &text)
}

pub(crate) fn reset_layout(store: &Store) -> Result<()> {
    save_layout(store, &default_layout())
}

fn rows_for(store: &Store, kind: &str) -> Result<Vec<MsgRow>> {
    Ok(match kind {
        "reply" => needs_reply(store)?,
        "unread" => store.list(&MessageFilter::Unread, None, 1000)?,
        "waiting" => awaiting(store)?,
        "flagged" => store.list(&MessageFilter::Flagged, None, 1000)?,
        "important" => important(store)?,
        "invoices" => invoices(store)?,
        "invites" => invites(store)?,
        "newsletters" => store.list(&MessageFilter::Newsletters, None, 1000)?,
        _ => vec![],
    })
}

pub(crate) fn build(store: &Store, settings: &AppSettings) -> Result<HomeScreen> {
    let now = Local::now();
    let reply = needs_reply(store)?;
    let accounts = store.accounts()?;
    let mut unread = 0;
    for a in &accounts {
        unread += store.unread_in_inbox(a.id)?;
    }

    // Anrede mit Vornamen aus dem ersten echten Konto („Kai Muster“ → „Kai“).
    let first_name = accounts
        .iter()
        .find(|a| a.kind == crate::model::AccountKind::Imap)
        .and_then(|a| a.name.split_whitespace().next())
        .unwrap_or("")
        .to_string();
    let greeting = if first_name.is_empty() {
        format::greeting(now)
    } else {
        format!("{}, {first_name}", format::greeting(now))
    };

    let chosen = layout(store);
    let mut widgets = vec![];
    for item in &chosen {
        let Some(kind) = KINDS.iter().find(|k| k.0 == item.kind) else {
            continue;
        };
        let rows = rows_for(store, kind.0)?;
        let max = match item.size {
            HomeSize::Small => 0,
            HomeSize::Medium => 3,
            HomeSize::Large => 6,
        };
        widgets.push(HomeWidget {
            kind: kind.0.into(),
            title: kind.1.into(),
            size: item.size,
            mailbox_key: kind.2.into(),
            count: rows.len() as u32,
            cards: cards(&rows, now, kind.0 == "waiting", max),
            empty_text: kind.3.into(),
        });
    }
    let available = KINDS
        .iter()
        .filter(|k| !chosen.iter().any(|i| i.kind == k.0))
        .map(|k| HomeChoice {
            kind: k.0.into(),
            title: k.1.into(),
        })
        .collect();

    Ok(HomeScreen {
        greeting,
        date_label: format::home_date(now),
        brief: brief(reply.len(), unread as usize),
        widgets,
        available,
        ai_enabled: settings.ai_enabled,
        note: "Zusammengestellt nach festen Regeln auf diesem Gerät.".into(),
    })
}

#[cfg(test)]
mod tests {
    use super::brief;

    #[test]
    fn brief_is_one_sentence() {
        assert_eq!(brief(0, 0), "Alles ruhig. Niemand wartet auf dich.");
        assert_eq!(brief(1, 9), "1 Mail braucht deine Antwort.");
        assert_eq!(brief(3, 0), "3 Mails brauchen deine Antwort.");
        assert_eq!(
            brief(0, 2),
            "Niemand wartet auf dich. 2 ungelesene Mails im Eingang."
        );
    }
}
