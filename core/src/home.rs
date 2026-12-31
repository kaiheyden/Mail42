//! Startseite: Begrüßung, ein Satz und frei anordenbare Kacheln. Ohne eigene Auswahl
//! bleibt sie bewusst ruhig: eine Liste „Das braucht dich“ und drei kleine Zähler.
//! Alles aus festen Regeln, ohne KI.

use std::collections::HashSet;

use chrono::Local;

use crate::error::Result;
use crate::format;
use crate::model::{
    FolderRole, HomeCard, HomeChip, HomeChoice, HomeLayoutItem, HomeScreen, HomeSize, HomeWidget,
};
use crate::settings::AppSettings;
use crate::store::{MessageFilter, MsgRow, Store};

const DAY: i64 = 86_400;

fn sender(m: &MsgRow) -> String {
    if m.from_name.trim().is_empty() || m.from_name.contains('@') || format::is_generic_name(&m.from_name) {
        crate::format::name_from_email(&m.from_email)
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

/// „Neu und wichtig“: ungelesene Mails im Eingang ohne Newsletter, dazu die wichtigen, neueste zuerst.
pub(crate) fn news(store: &Store) -> Result<Vec<MsgRow>> {
    let mut rows: Vec<MsgRow> = store
        .list(&MessageFilter::Unread, None, 200)?
        .into_iter()
        .filter(|m| !m.is_newsletter)
        .collect();
    let have: HashSet<i64> = rows.iter().map(|m| m.id).collect();
    rows.extend(
        important(store)?
            .into_iter()
            .filter(|m| !have.contains(&m.id)),
    );
    rows.sort_by(|a, b| b.date.cmp(&a.date));
    rows.truncate(60);
    Ok(rows)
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
            account_id: m.account_id,
            sender: if sent {
                format!("An {}", first_recipient(m))
            } else {
                sender(m)
            },
            time: format::list_date(m.date, now),
            title: if m.subject.is_empty() {
                "(Kein Betreff)".into()
            } else {
                m.subject.clone()
            },
            line: crate::mime::tidy_preview(&m.preview)
                .chars()
                .take(140)
                .collect(),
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

/// Der Tag in einer Zeile. Entsteht aus festen Regeln, nicht aus einer KI.
fn brief(reply: usize, unread: usize) -> String {
    let unread_part = plural(unread, "ungelesene Mail", "ungelesene Mails");
    match (reply, unread) {
        (0, 0) => "Alles ruhig. Niemand wartet auf dich.".into(),
        (0, _) => format!("Niemand wartet auf dich · {unread_part} im Eingang"),
        (1, 0) => "1 Mail braucht dich".into(),
        (n, 0) => format!("{n} Mails brauchen dich"),
        (1, _) => format!("1 Mail braucht dich · {unread_part}"),
        (n, _) => format!("{n} Mails brauchen dich · {unread_part}"),
    }
}

/// Alle Kacheln, die es gibt: Art, Titel, Postfach, Text wenn leer.
const KINDS: [(&str, &str, &str, &str); 12] = [
    (
        "news",
        "Neu und wichtig",
        "unread",
        "Nichts Neues. Keine Panik.",
    ),
    (
        "reply",
        "Wichtig",
        "smart:reply",
        "Nichts mehr offen. Keine Panik.",
    ),
    (
        "inbox",
        "Posteingang",
        "all-inboxes",
        "Der Eingang ist leer.",
    ),
    ("unread", "Ungelesen", "unread", "Alles gelesen."),
    (
        "waiting",
        "Warte auf Antwort",
        "smart:waiting",
        "Du wartest auf niemanden.",
    ),
    ("drafts", "Entwürfe", "", "Keine Entwürfe."),
    ("flagged", "Markiert", "flagged", "Nichts markiert."),
    (
        "important",
        "Wichtig heute",
        "smart:important",
        "Heute nichts Dringendes.",
    ),
    (
        "invoices",
        "Rechnungen",
        "smart:invoices",
        "Keine neuen Rechnungen.",
    ),
    (
        "invites",
        "Termine",
        "smart:invites",
        "Keine neuen Einladungen.",
    ),
    (
        "newsletters",
        "Newsletter",
        "smart:newsletters",
        "Keine Newsletter.",
    ),
    (
        "calendar",
        "Kalender",
        "calendar",
        "Keine Termine in den nächsten Tagen.",
    ),
];

/// „v2“: Mit dem Aussehen im Stil des Leitstands beginnt jede Startseite einmal mit der neuen Anordnung.
const LAYOUT_KEY: &str = "home_layout_v2";

pub(crate) fn default_layout() -> Vec<HomeLayoutItem> {
    let item = |kind: &str, size| HomeLayoutItem {
        kind: kind.into(),
        size,
    };
    vec![
        item("reply", HomeSize::Large),
        item("calendar", HomeSize::Medium),
        item("waiting", HomeSize::Medium),
        item("inbox", HomeSize::Small),
        item("drafts", HomeSize::Small),
        item("flagged", HomeSize::Small),
        item("invoices", HomeSize::Small),
        item("invites", HomeSize::Small),
        item("newsletters", HomeSize::Small),
        item("news", HomeSize::Medium),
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
    // Die Kalender-Kachel kam später dazu: einmalig an zweiter Stelle einfügen, danach entscheidet der Nutzer.
    if store.setting(CALENDAR_ADDED_KEY).as_deref() != Some("1") {
        if !out.iter().any(|i| i.kind == "calendar") {
            out.insert(
                out.len().min(1),
                HomeLayoutItem {
                    kind: "calendar".into(),
                    size: HomeSize::Medium,
                },
            );
            let _ = save_layout(store, &out);
        }
        let _ = store.set_setting(CALENDAR_ADDED_KEY, "1");
    }
    // „Neu und wichtig“ (wie im Leitstand) kam am 5.12.2026 dazu: einmalig unten anfügen, auch bei eigener Anordnung.
    if store.setting(NEWS_ADDED_KEY).as_deref() != Some("1") {
        if !out.iter().any(|i| i.kind == "news") {
            out.push(HomeLayoutItem {
                kind: "news".into(),
                size: HomeSize::Medium,
            });
            let _ = save_layout(store, &out);
        }
        let _ = store.set_setting(NEWS_ADDED_KEY, "1");
    }
    out
}

const NEWS_ADDED_KEY: &str = "home_news_added";

const CALENDAR_ADDED_KEY: &str = "home_calendar_added";

pub(crate) fn save_layout(store: &Store, items: &[HomeLayoutItem]) -> Result<()> {
    let mut seen = HashSet::new();
    let text = items
        .iter()
        .filter(|i| KINDS.iter().any(|k| k.0 == i.kind) && seen.insert(i.kind.clone()))
        .map(|i| format!("{}:{}", i.kind, size_name(i.size)))
        .collect::<Vec<_>>()
        .join(",");
    store.set_setting(LAYOUT_KEY, &text)?;
    // Wer selbst anordnet, hat entschieden: neue Kacheln nicht mehr von allein einfügen.
    store.set_setting(NEWS_ADDED_KEY, "1")?;
    store.set_setting(CALENDAR_ADDED_KEY, "1")
}

fn image_key(kind: &str) -> String {
    format!("home_image:{kind}")
}

/// Ein eigenes Bild oder Logo für eine Kachel merken; ein leerer Pfad entfernt es wieder.
pub(crate) fn set_image(store: &Store, kind: &str, path: &str) -> Result<()> {
    if !KINDS.iter().any(|k| k.0 == kind) {
        return Err(crate::error::Mail42Error::InvalidInput(format!(
            "Unbekannte Kachel {kind}"
        )));
    }
    store.set_setting(&image_key(kind), path.trim())
}

pub(crate) fn reset_layout(store: &Store) -> Result<()> {
    save_layout(store, &default_layout())
}

/// Alle Entwurfsordner: Schlüssel des ersten (zum Öffnen) und ihre Mails, neueste zuerst.
fn drafts(store: &Store) -> Result<(String, Vec<MsgRow>)> {
    let mut key = String::new();
    let mut rows = vec![];
    for account in store.accounts()? {
        for folder in store.folders(account.id)? {
            if folder.role != FolderRole::Drafts {
                continue;
            }
            let found = store.list(&MessageFilter::Folder(folder.id), None, 200)?;
            if key.is_empty() || (rows.is_empty() && !found.is_empty()) {
                key = format!("folder:{}", folder.id);
            }
            rows.extend(found);
        }
    }
    rows.sort_by_key(|m| std::cmp::Reverse(m.date));
    Ok((key, rows))
}

fn rows_for(store: &Store, kind: &str) -> Result<Vec<MsgRow>> {
    Ok(match kind {
        "reply" => needs_reply(store)?,
        // Beim Posteingang zählt nur Ungelesenes (siehe `build`): gleich nur das laden.
        "inbox" => store.list(&MessageFilter::Unread, None, 1000)?,
        "unread" => store.list(&MessageFilter::Unread, None, 1000)?,
        "news" => news(store)?,
        "waiting" => awaiting(store)?,
        "drafts" => drafts(store)?.1,
        "flagged" => store.list(&MessageFilter::Flagged, None, 1000)?,
        "important" => important(store)?,
        "invoices" => invoices(store)?,
        "invites" => invites(store)?,
        "newsletters" => store.list(&MessageFilter::Newsletters, None, 1000)?,
        _ => vec![],
    })
}

/// Der erste Empfänger als Name (wie überall: nie eine nackte Adresse).
fn first_recipient(m: &MsgRow) -> String {
    let first = m.to_list.split(',').next().unwrap_or("").trim();
    match first.split_once('<') {
        Some((name, _)) if !name.trim().trim_matches('"').is_empty() => {
            name.trim().trim_matches('"').to_string()
        }
        _ => crate::format::name_from_email(first.trim_matches(['<', '>'])),
    }
}

fn subject(m: &MsgRow) -> String {
    if m.subject.is_empty() {
        "(Kein Betreff)".into()
    } else {
        m.subject.clone()
    }
}

/// „AK“ aus „Andreas Klug“, „H“ aus „hausverwaltung@…“.
pub(crate) fn initials(name: &str) -> String {
    let letters: Vec<char> = name
        .split(|c: char| c.is_whitespace() || c == '.' || c == '-' || c == '@')
        .filter_map(|w| w.chars().find(|c| c.is_alphanumeric()))
        .collect();
    match letters.as_slice() {
        [] => "?".into(),
        [one] => one.to_uppercase().collect(),
        [first, .., last] => first.to_uppercase().chain(last.to_uppercase()).collect(),
    }
}

/// Die verschiedenen Absender in Reihenfolge: Initialen der ersten drei und ein Satz mit Namen.
fn people(rows: &[MsgRow]) -> (Vec<String>, String) {
    let mut names: Vec<String> = vec![];
    let mut seen: HashSet<String> = HashSet::new();
    for m in rows {
        let name = sender(m);
        if seen.insert(name.clone()) {
            names.push(name);
        }
    }
    let faces = names.iter().take(3).map(|n| initials(n)).collect();
    let text = match names.len() {
        0 => String::new(),
        1 => names[0].clone(),
        2 => format!("{} und {}", names[0], names[1]),
        n => format!("{}, {} und {} weitere", names[0], names[1], n - 2),
    };
    (faces, text)
}

/// Die Zeile unter der Zahl.
fn hint(kind: &str, rows: &[MsgRow], now: chrono::DateTime<Local>) -> String {
    let Some(first) = rows.first() else {
        return String::new();
    };
    match kind {
        // Beim Posteingang sind `rows` schon nur die ungelesenen (siehe `build`).
        "inbox" => format!("zuletzt {}", sender(first)),
        "waiting" => {
            // Die Mail, die am längsten ohne Antwort ist.
            let oldest = rows.iter().min_by_key(|m| m.date).unwrap_or(first);
            let days = (now.timestamp() - oldest.date).max(0) / DAY;
            let since = match days {
                0 => "seit heute".to_string(),
                1 => "seit gestern".to_string(),
                n => format!("seit {n} Tagen"),
            };
            format!(
                "{since} · {} · {}",
                first_recipient(oldest),
                subject(oldest)
            )
        }
        "drafts" => {
            let to = first_recipient(first);
            if to.is_empty() {
                subject(first)
            } else {
                format!("An {to}")
            }
        }
        "unread" | "flagged" | "invoices" | "invites" | "newsletters" | "important" => {
            format!("zuletzt {}", sender(first))
        }
        _ => String::new(),
    }
}

fn caption(kind: &str, count: usize) -> String {
    match (kind, count) {
        ("inbox", _) => "ungelesen".into(),
        ("reply", 1) => "Mail braucht dich".into(),
        ("reply", _) => "Mails brauchen dich".into(),
        ("waiting", _) => "ohne Antwort".into(),
        (_, 1) => "Mail".into(),
        _ => "Mails".into(),
    }
}

/// „Alles andere“: Kategorien und Newsletter, jeweils mit Anzahl.
fn chips(store: &Store) -> Result<Vec<HomeChip>> {
    let mut out = vec![];
    for (name, _) in store.categories()? {
        let count = store.count(&MessageFilter::Category(name.clone()))?.min(1000) as usize;
        if count > 0 {
            out.push(HomeChip {
                mailbox_key: format!("category:{name}"),
                title: name,
                count: count as u32,
            });
        }
    }
    let newsletters = store.count(&MessageFilter::Newsletters)?.min(1000) as usize;
    if newsletters > 0 {
        out.push(HomeChip {
            title: "Newsletter".into(),
            count: newsletters as u32,
            mailbox_key: "smart:newsletters".into(),
        });
    }
    Ok(out)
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
        if kind.0 == "calendar" {
            // Termine statt Mails: Anzahl der nächsten 7 Tage, darunter der nächste Termin.
            let days = crate::calendar::agenda(store, 7, now.date_naive())?;
            let total: usize = days.iter().map(|d| d.events.len()).sum();
            let next = days
                .iter()
                .find_map(|d| {
                    d.events
                        .first()
                        .map(|e| format!("{} · {} {}", d.title, e.time_label, e.title))
                })
                .unwrap_or_default();
            widgets.push(HomeWidget {
                kind: kind.0.into(),
                title: kind.1.into(),
                size: item.size,
                mailbox_key: kind.2.into(),
                count: total as u32,
                cards: vec![],
                empty_text: kind.3.into(),
                hint: next,
                faces: vec![],
                people: String::new(),
                caption: if total == 1 {
                    "Termin".into()
                } else {
                    "Termine".into()
                },
                image: store.setting(&image_key(kind.0)).unwrap_or_default(),
            });
            continue;
        }
        // „Braucht dich“ ist oben schon berechnet: nicht noch einmal.
        let mut drafts_key = String::new();
        let mut rows = match kind.0 {
            "reply" => reply.clone(),
            "drafts" => {
                let (key, rows) = drafts(store)?;
                drafts_key = key;
                rows
            }
            _ => rows_for(store, kind.0)?,
        };
        // Posteingang: Kai will nicht „1000 Mails“ sehen, sondern nur, was ungelesen ist.
        if kind.0 == "inbox" {
            rows.retain(|m| !m.seen);
        }
        let max = match item.size {
            HomeSize::Small => 0,
            HomeSize::Medium => 3,
            HomeSize::Large => 6,
        };
        let (faces, people) = people(&rows);
        widgets.push(HomeWidget {
            kind: kind.0.into(),
            title: kind.1.into(),
            size: item.size,
            mailbox_key: if kind.0 == "drafts" {
                drafts_key
            } else {
                kind.2.into()
            },
            count: rows.len() as u32,
            cards: cards(
                &rows,
                now,
                kind.0 == "waiting",
                if kind.0 == "news" { 60 } else { max },
            ),
            empty_text: if kind.0 == "inbox" {
                "Alles gelesen. Keine Panik.".into()
            } else {
                kind.3.into()
            },
            hint: hint(kind.0, &rows, now),
            faces,
            people,
            caption: caption(kind.0, rows.len()),
            image: store.setting(&image_key(kind.0)).unwrap_or_default(),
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
        chips: chips(store)?,
        ai_enabled: settings.ai_enabled,
        note: String::new(),
    })
}

#[cfg(test)]
mod tests {
    use super::{brief, initials};

    #[test]
    fn brief_is_one_line() {
        assert_eq!(brief(0, 0), "Alles ruhig. Niemand wartet auf dich.");
        assert_eq!(brief(1, 9), "1 Mail braucht dich · 9 ungelesene Mails");
        assert_eq!(brief(3, 0), "3 Mails brauchen dich");
        assert_eq!(
            brief(0, 2),
            "Niemand wartet auf dich · 2 ungelesene Mails im Eingang"
        );
    }

    #[test]
    fn initials_for_the_small_circles() {
        assert_eq!(initials("Andreas Klug"), "AK");
        assert_eq!(initials("petra"), "P");
        assert_eq!(initials("Hausverwaltung Sommer GmbH"), "HG");
        assert_eq!(initials("info@firma.example"), "IE");
        assert_eq!(initials(""), "?");
    }
}

#[cfg(test)]
pub(crate) fn rows_for_pub(store: &Store, kind: &str) -> Result<Vec<MsgRow>> {
    rows_for(store, kind)
}

#[cfg(test)]
pub(crate) fn chips_pub(store: &Store) -> Result<Vec<HomeChip>> {
    chips(store)
}
