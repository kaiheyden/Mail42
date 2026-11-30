//! Homescreen: die wichtigsten Dinge auf einen Blick, in Kacheln.
//!
//! Ohne KI (Phase 0) zeigen die Kacheln Zähler und einfache Regeln.
//! Mit KI (Phase 3) kommt pro Kachel eine kurze Zusammenfassung dazu.

use std::collections::HashSet;

use chrono::Local;

use crate::error::Result;
use crate::format;
use crate::model::{HomeScreen, HomeTile, TileItem, TileKind};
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

/// Wartet auf Antwort: Mails von Kontakten der letzten 14 Tage, noch nicht beantwortet.
pub(crate) fn waiting(store: &Store) -> Result<Vec<MsgRow>> {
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
    let waiting = waiting(store)?;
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
            accent: palette.accent.clone(),
        },
        HomeTile {
            kind: TileKind::WaitingForReply,
            title: "Wartet auf Antwort".into(),
            headline: waiting.len().to_string(),
            caption: count_caption(
                waiting.len(),
                "Person wartet auf dich",
                "Personen warten auf dich",
                "Niemand wartet",
            ),
            items: items(&waiting, |m| {
                format!("seit {}", format::list_date(m.date, now))
            }),
            mailbox_key: "smart:waiting".into(),
            ai_summary: String::new(),
            accent: palette.flag.clone(),
        },
        HomeTile {
            kind: TileKind::Invitations,
            title: "Termine und Einladungen".into(),
            headline: invites.len().to_string(),
            caption: count_caption(
                invites.len(),
                "Einladung",
                "Einladungen",
                "Keine offenen Einladungen",
            ),
            items: items(&invites, subject),
            mailbox_key: "smart:invites".into(),
            ai_summary: String::new(),
            accent: "#30A46C".into(),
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
            accent: "#E5484D".into(),
        },
        HomeTile {
            kind: TileKind::Newsletters,
            title: "Newsletter".into(),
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
        greeting: format::greeting(now),
        date_label: format::home_date(now),
        tiles,
        ai_enabled: settings.ai_enabled,
        note: if settings.ai_enabled {
            "KI-Zusammenfassungen kommen in einer späteren Version. Bis dahin zeigen die Kacheln Zähler und Regeln.".into()
        } else {
            "KI ist ausgeschaltet. Die Kacheln zeigen Zähler und einfache Regeln.".into()
        },
    })
}
