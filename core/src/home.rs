//! Startseite: bewusst ruhig. Begrüßung, ein Satz, eine Liste „Das braucht dich“
//! und drei kleine Zähler. Alles aus festen Regeln, ohne KI.

use std::collections::HashSet;

use chrono::Local;

use crate::error::Result;
use crate::format;
use crate::model::{HomeCard, HomeColumn, HomeCounter, HomeScreen};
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

fn cards(rows: &[MsgRow], now: chrono::DateTime<Local>, sent: bool) -> Vec<HomeCard> {
    rows.iter()
        .take(6)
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

pub(crate) fn build(store: &Store, settings: &AppSettings, dark: bool) -> Result<HomeScreen> {
    let now = Local::now();
    let palette = if dark {
        crate::theme::dark_colors()
    } else {
        crate::theme::light_colors()
    };

    let reply = needs_reply(store)?;
    let awaiting = awaiting(store)?;
    let accounts = store.accounts()?;
    let mut unread = 0;
    for a in &accounts {
        unread += store.unread_in_inbox(a.id)?;
    }
    let flagged = store.list(&MessageFilter::Flagged, None, 1000)?.len() as u32;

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

    let counter = |title: &str, value: u32, key: &str| HomeCounter {
        title: title.into(),
        value,
        mailbox_key: key.into(),
    };

    Ok(HomeScreen {
        greeting,
        date_label: format::home_date(now),
        brief: brief(reply.len(), unread as usize),
        focus: HomeColumn {
            title: "Das braucht dich".into(),
            accent: palette.accent.clone(),
            mailbox_key: "smart:reply".into(),
            count: reply.len() as u32,
            cards: cards(&reply, now, false),
            empty_text: "Hier ist gerade nichts zu tun.".into(),
        },
        counters: vec![
            counter("Ungelesen", unread, "all-inboxes"),
            counter("Warten auf Antwort", awaiting.len() as u32, "smart:waiting"),
            counter("Markiert", flagged, "flagged"),
        ],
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
