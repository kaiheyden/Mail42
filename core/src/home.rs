//! Homescreen: die wichtigsten Dinge auf einen Blick, in Kacheln.
//!
//! Ohne KI (Phase 0) zeigen die Kacheln Zähler und einfache Regeln.
//! Mit KI (Phase 3) kommt pro Kachel eine kurze Zusammenfassung dazu.

use std::collections::HashSet;

use chrono::Local;

use crate::error::Result;
use crate::format;
use crate::model::{HomeCard, HomeColumn, HomeScreen, HomeTile, TileItem, TileKind};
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

pub(crate) fn newsletters(store: &Store) -> Result<Vec<MsgRow>> {
    Ok(store
        .list(&MessageFilter::Newsletters, None, 300)?
        .into_iter()
        .filter(|m| !m.seen)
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

fn items(rows: &[MsgRow], subtitle: impl Fn(&MsgRow) -> String) -> Vec<TileItem> {
    rows.iter()
        .take(3)
        .map(|m| TileItem {
            message_id: m.id,
            title: sender(m),
            subtitle: subtitle(m),
        })
        .collect()
}

fn cards(rows: &[MsgRow], now: chrono::DateTime<Local>, sent: bool) -> Vec<HomeCard> {
    rows.iter()
        .take(4)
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

/// Der Tag in zwei, drei Sätzen. Entsteht aus festen Regeln, nicht aus einer KI.
fn brief(reply: usize, dates: usize, awaiting: usize, newsletters: usize) -> String {
    if reply + dates + awaiting == 0 {
        return if newsletters > 0 {
            format!(
                "Alles ruhig. Niemand wartet auf dich, und {} zum späteren Lesen.",
                if newsletters == 1 {
                    "1 Newsletter liegt".to_string()
                } else {
                    format!("{newsletters} Newsletter liegen")
                }
            )
        } else {
            "Alles ruhig. Niemand wartet auf dich.".into()
        };
    }
    let mut parts = vec![];
    if reply > 0 {
        parts.push(if reply == 1 {
            "1 Mail braucht deine Antwort".to_string()
        } else {
            format!("{reply} Mails brauchen deine Antwort")
        });
    }
    if dates > 0 {
        parts.push(if dates == 1 {
            "1 Termin steht an".to_string()
        } else {
            format!("{dates} Termine stehen an")
        });
    }
    if awaiting > 0 {
        parts.push(format!(
            "bei {} wartest du noch auf andere",
            plural(awaiting, "Mail", "Mails")
        ));
    }
    let mut text = match parts.len() {
        1 => parts[0].clone(),
        2 => format!("{} und {}", parts[0], parts[1]),
        _ => format!("{}, {} und {}", parts[0], parts[1], parts[2]),
    };
    text.push('.');
    if newsletters > 0 {
        text.push_str(&format!(
            " {} warten.",
            if newsletters == 1 {
                "1 Newsletter kann".to_string()
            } else {
                format!("{newsletters} Newsletter können")
            }
        ));
    }
    text
}

pub(crate) fn build(store: &Store, settings: &AppSettings, dark: bool) -> Result<HomeScreen> {
    let now = Local::now();
    let palette = if dark {
        crate::theme::dark_colors()
    } else {
        crate::theme::light_colors()
    };
    let subject = |m: &MsgRow| {
        if m.subject.is_empty() {
            "(Kein Betreff)".to_string()
        } else {
            m.subject.clone()
        }
    };

    let important = important(store)?;
    let reply = needs_reply(store)?;
    let awaiting = awaiting(store)?;
    let invites = invites(store)?;
    let invoices = invoices(store)?;
    let newsletters = newsletters(store)?;
    let accounts = store.accounts()?;

    let mut account_items = vec![];
    let mut unread_total = 0;
    for a in &accounts {
        let unread = store.unread_in_inbox(a.id)?;
        unread_total += unread;
        account_items.push(TileItem {
            message_id: 0,
            title: a.name.clone(),
            subtitle: match unread {
                0 => "Alles gelesen".into(),
                1 => "1 ungelesen".into(),
                n => format!("{n} ungelesen"),
            },
        });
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

    let columns = vec![
        HomeColumn {
            title: "Braucht deine Antwort".into(),
            accent: palette.accent.clone(),
            mailbox_key: "smart:reply".into(),
            count: reply.len() as u32,
            cards: cards(&reply, now, false),
            empty_text: "Niemand wartet auf dich.".into(),
        },
        HomeColumn {
            title: "Termine und Fristen".into(),
            accent: palette.flag.clone(),
            mailbox_key: "smart:invites".into(),
            count: invites.len() as u32,
            cards: cards(&invites, now, false),
            empty_text: "Keine offenen Einladungen.".into(),
        },
        HomeColumn {
            title: "Wartet auf andere".into(),
            accent: palette.text_tertiary.clone(),
            mailbox_key: "smart:waiting".into(),
            count: awaiting.len() as u32,
            cards: cards(&awaiting, now, true),
            empty_text: "Du wartest auf niemanden.".into(),
        },
    ];

    let count_caption = |n: usize, one: &str, many: &str, none: &str| match n {
        0 => none.to_string(),
        1 => one.to_string(),
        _ => many.to_string(),
    };

    let tiles = vec![
        HomeTile {
            kind: TileKind::ImportantToday,
            title: "Wichtig heute".into(),
            headline: important.len().to_string(),
            caption: count_caption(
                important.len(),
                "wichtige Mail",
                "wichtige Mails",
                "Nichts Dringendes",
            ),
            items: items(&important, subject),
            mailbox_key: "smart:important".into(),
            ai_summary: String::new(),
            accent: palette.danger.clone(),
        },
        HomeTile {
            kind: TileKind::Invoices,
            title: "Rechnungen und Belege".into(),
            headline: invoices.len().to_string(),
            caption: count_caption(
                invoices.len(),
                "in den letzten 30 Tagen",
                "in den letzten 30 Tagen",
                "Keine neuen Rechnungen",
            ),
            items: items(&invoices, subject),
            mailbox_key: "smart:invoices".into(),
            ai_summary: String::new(),
            accent: palette.success.clone(),
        },
        HomeTile {
            kind: TileKind::Newsletters,
            title: "Später lesen".into(),
            headline: newsletters.len().to_string(),
            caption: count_caption(
                newsletters.len(),
                "ungelesener Newsletter",
                "ungelesene Newsletter",
                "Alles gelesen",
            ),
            items: items(&newsletters, subject),
            mailbox_key: "smart:newsletters".into(),
            ai_summary: String::new(),
            accent: "#8E4EC6".into(),
        },
        HomeTile {
            kind: TileKind::Accounts,
            title: "Konten".into(),
            headline: unread_total.to_string(),
            caption: "ungelesen insgesamt".into(),
            items: account_items,
            mailbox_key: "all-inboxes".into(),
            ai_summary: String::new(),
            accent: palette.text_secondary.clone(),
        },
    ];

    Ok(HomeScreen {
        greeting,
        date_label: format::home_date(now),
        brief: brief(
            reply.len(),
            invites.len(),
            awaiting.len(),
            newsletters.len(),
        ),
        columns,
        tiles,
        ai_enabled: settings.ai_enabled,
        note: if settings.ai_enabled {
            "Zusammengestellt nach festen Regeln auf diesem Gerät. Zusammenfassungen der KI folgen, sobald eine KI verbunden ist.".into()
        } else {
            "Zusammengestellt nach festen Regeln auf diesem Gerät. Die KI ist aus, keine Mail verlässt den Computer.".into()
        },
    })
}

#[cfg(test)]
mod tests {
    use super::brief;

    #[test]
    fn brief_reads_like_a_sentence() {
        assert_eq!(brief(0, 0, 0, 0), "Alles ruhig. Niemand wartet auf dich.");
        assert_eq!(brief(1, 0, 0, 0), "1 Mail braucht deine Antwort.");
        assert_eq!(
            brief(3, 1, 2, 5),
            "3 Mails brauchen deine Antwort, 1 Termin steht an und bei 2 Mails wartest du noch auf andere. 5 Newsletter können warten."
        );
        assert_eq!(
            brief(0, 2, 1, 0),
            "2 Termine stehen an und bei 1 Mail wartest du noch auf andere."
        );
    }
}
