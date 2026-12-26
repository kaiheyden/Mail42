//! Deep Thought schlägt von sich aus etwas vor: Termine aus Mails, die noch nicht im Kalender stehen,
//! und Mails, auf die jemand seit ein paar Tagen eine Antwort erwartet. Alles nach festen Regeln
//! im Kern, ohne KI und ohne Kosten. Ausführen tut die Oberfläche erst auf Tipp des Nutzers.

use chrono::Local;

use crate::engine::MailEngine;
use crate::error::Result;
use crate::model::{BtSuggestion, FolderRole};
use crate::store::MessageFilter;

const DISMISSED: &str = "bt.dismissed";
const DAY: i64 = 86_400;

fn dismissed(engine: &MailEngine) -> Vec<String> {
    engine
        .store()
        .setting(DISMISSED)
        .unwrap_or_default()
        .lines()
        .map(str::to_string)
        .collect()
}

pub(crate) fn dismiss(engine: &MailEngine, key: &str) -> Result<()> {
    let mut all = dismissed(engine);
    let mut keys = vec![key.to_string()];
    // Ein abgelehnter Termin gilt für den ganzen Verlauf: dieselbe Sache aus der Antwort nicht noch einmal.
    if let Some(id) = key.strip_prefix("termin:").and_then(|i| i.parse::<i64>().ok()) {
        if let Ok(row) = engine.store().message(id) {
            let subj = clean_subject(&row.subject).to_lowercase();
            if !subj.is_empty() {
                keys.push(format!("termin-betreff:{subj}"));
            }
        }
    }
    for k in keys {
        if !all.iter().any(|x| *x == k) {
            all.push(k);
        }
    }
    // Nur die letzten 300 merken, damit die Liste nicht endlos wächst.
    let start = all.len().saturating_sub(300);
    engine
        .store()
        .set_setting(DISMISSED, &all[start..].join("\n"))
}

/// Betreff ohne „Re:“, „AW:“, „Fwd:“ davor.
fn clean_subject(subject: &str) -> String {
    let mut s = subject.trim();
    loop {
        let lower = s.to_lowercase();
        match ["re:", "aw:", "wg:", "fw:", "fwd:"]
            .iter()
            .find(|p| lower.starts_with(**p))
        {
            Some(p) => s = s[p.len()..].trim_start(),
            None => return s.to_string(),
        }
    }
}

fn short_name(name: &str, email: &str) -> String {
    if name.trim().is_empty() {
        email.to_string()
    } else {
        name.trim().to_string()
    }
}

/// Wörter eines Titels, die etwas sagen (ab fünf Buchstaben).
fn words(text: &str) -> Vec<String> {
    text.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| w.chars().count() >= 5)
        .map(str::to_string)
        .collect()
}

/// Steht so ein Termin schon im Kalender? Gleiche Zeit (±30 Minuten), oder am selben Tag
/// mit ähnlichem Titel.
fn already_in_calendar(store: &crate::store::Store, start: i64, title: &str) -> bool {
    let near: i64 = store
        .conn
        .query_row(
            "SELECT COUNT(*) FROM events WHERE deleted=0 AND ABS(start_ts - ?1) <= 1800",
            [start],
            |r| r.get(0),
        )
        .unwrap_or(0);
    if near > 0 {
        return true;
    }
    let wanted = words(title);
    if wanted.is_empty() {
        return false;
    }
    let mut st = match store
        .conn
        .prepare("SELECT title FROM events WHERE deleted=0 AND start_ts BETWEEN ?1 AND ?2")
    {
        Ok(st) => st,
        Err(_) => return false,
    };
    let titles: Vec<String> = st
        .query_map([start - 14 * 3600, start + 14 * 3600], |r| r.get(0))
        .map(|rows| rows.filter_map(|t| t.ok()).collect())
        .unwrap_or_default();
    titles.iter().any(|t| words(t).iter().any(|w| wanted.contains(w)))
}

/// Höchstens `limit` Vorschläge, wichtigste zuerst: erst Termine, dann offene Antworten.
pub(crate) fn suggestions(engine: &MailEngine, limit: usize) -> Result<Vec<BtSuggestion>> {
    if engine.store().setting("ui.bt_suggestions").as_deref() == Some("0") {
        return Ok(Vec::new());
    }
    let now = Local::now().timestamp();
    let gone = dismissed(engine);
    let (inbox, own, answered_ids) = {
        let s = engine.store();
        let inbox = s.list(&MessageFilter::AllInboxes, None, 120)?;
        let own = s.own_addresses()?;
        // Worauf schon geantwortet wurde: Message-IDs, auf die sich Gesendetes bezieht.
        let mut answered = std::collections::HashSet::new();
        for m in s.list(&MessageFilter::Sent, None, 300)? {
            for r in m.refs.split_whitespace() {
                answered.insert(r.trim_matches(['<', '>']).to_lowercase());
            }
        }
        (inbox, own, answered)
    };

    let mut out = Vec::new();
    // Betreffe, zu denen schon ein Termin eingetragen oder abgelehnt wurde: auch spätere Mails im
    // selben Verlauf fragen dann nicht noch einmal (Kai 09.12.2026).
    let mut handled: std::collections::HashSet<String> = gone
        .iter()
        .filter_map(|k| k.strip_prefix("termin-betreff:").map(str::to_string))
        .collect();
    for row in inbox.iter().filter(|r| now - r.date < 30 * DAY) {
        if matches!(crate::calendar::hint_state(&engine.store(), row.id), Ok(Some(_))) {
            handled.insert(clean_subject(&row.subject).to_lowercase());
        }
    }
    // 1. Termine aus Mails der letzten zehn Tage, die noch nicht im Kalender stehen.
    for row in inbox.iter().filter(|r| now - r.date < 10 * DAY).take(40) {
        if row.is_newsletter || row.is_invoice || row.has_invite {
            continue;
        }
        if own.contains(&row.from_email.to_lowercase()) {
            continue;
        }
        let key = format!("termin:{}", row.id);
        let subject = clean_subject(&row.subject).to_lowercase();
        if gone.contains(&key) || (!subject.is_empty() && handled.contains(&subject)) {
            continue;
        }
        // Nur Mails, deren Inhalt schon da ist: Vorschläge sollen nichts nachladen.
        let raw = match engine.store().raw(row.id) {
            Ok(Some(r)) => r,
            _ => continue,
        };
        let text = crate::mime::parse(&raw)
            .and_then(|m| m.body_text(0).map(|t| t.to_string()))
            .unwrap_or_default();
        let sender = short_name(&row.from_name, &row.from_email);
        let hint = crate::calendar::mail_hint(
            &engine.store(),
            row.id,
            &row.subject,
            &text,
            &sender,
            row.date,
            Local::now(),
        );
        let Ok(Some(hint)) = hint else { continue };
        // Vorbei ist vorbei: auch ein Termin, der heute schon begonnen hat, wird nicht mehr vorgeschlagen.
        let end = hint.draft.end.max(hint.draft.start);
        if hint.entered || hint.undated || hint.draft.start < now || end < now {
            continue;
        }
        if already_in_calendar(&engine.store(), hint.draft.start, &format!("{} {}", hint.draft.title, row.subject)) {
            continue;
        }
        // Derselbe Termin aus mehreren Mails eines Verlaufs: nur einmal.
        if !subject.is_empty() && !handled.insert(subject.clone()) {
            continue;
        }
        if matches!(crate::calendar::hint_state(&engine.store(), row.id), Ok(Some((ref st, _))) if st == "dismissed")
        {
            continue;
        }
        let mut detail = format!("{} · aus der Mail von {sender}", hint.when_label);
        if !hint.conflict.is_empty() {
            detail.push_str(&format!(" · {}", hint.conflict));
        }
        out.push(BtSuggestion {
            key,
            kind: "termin".into(),
            title: match clean_subject(&row.subject) {
                s if s.is_empty() => "Termin eintragen?".into(),
                s => format!("Termin eintragen: {s}"),
            },
            detail,
            message_id: row.id,
            action_label: "Eintragen".into(),
        });
    }

    // 2. Mails von Menschen, gelesen, seit zwei bis vierzehn Tagen ohne Antwort, die eine Frage stellen
    //    oder markiert sind.
    for row in &inbox {
        let age = now - row.date;
        if !(2 * DAY..14 * DAY).contains(&age) || !row.seen || row.answered {
            continue;
        }
        if row.is_newsletter || row.is_invoice || row.has_invite || row.role != FolderRole::Inbox {
            continue;
        }
        let from = row.from_email.to_lowercase();
        if own.contains(&from) || from.contains("noreply") || from.contains("no-reply") {
            continue;
        }
        let id = row.message_id.trim_matches(['<', '>']).to_lowercase();
        if !id.is_empty() && answered_ids.contains(&id) {
            continue;
        }
        if !(row.flagged || row.preview.contains('?')) {
            continue;
        }
        let key = format!("antwort:{}", row.id);
        if gone.contains(&key) {
            continue;
        }
        let days = age / DAY;
        out.push(BtSuggestion {
            key,
            kind: "antwort".into(),
            title: format!(
                "{} wartet seit {} auf Antwort",
                short_name(&row.from_name, &row.from_email),
                if days == 1 {
                    "einem Tag".to_string()
                } else {
                    format!("{days} Tagen")
                }
            ),
            detail: match clean_subject(&row.subject) {
                s if s.is_empty() => "(ohne Betreff)".into(),
                s => s,
            },
            message_id: row.id,
            action_label: "Antworten".into(),
        });
    }
    out.truncate(limit);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn appointment_already_in_calendar_is_not_suggested_again() {
        let dir = tempfile::tempdir().unwrap();
        let store = crate::store::Store::open(&dir.path().join("a.db")).unwrap();
        let cal = crate::calendar::local_calendar(&store).unwrap();
        let at = 1_800_000_000;
        store.conn.execute(
            "INSERT INTO events (calendar_id, uid, title, start_ts, end_ts) VALUES (?1, 'x', 'Kundentermin Quillmann', ?2, ?3)",
            rusqlite::params![cal, at, at + 3600],
        ).unwrap();
        assert!(already_in_calendar(&store, at + 600, "Begehung"));
        assert!(already_in_calendar(&store, at + 4 * 3600, "AW: Termin Quillmann Video"));
        assert!(!already_in_calendar(&store, at + 4 * 3600, "Wartung Denfeld"));
        assert!(!already_in_calendar(&store, at + 3 * 86_400, "Quillmann"));
    }

    #[test]
    fn demo_mailbox_gives_suggestions_that_can_be_dismissed() {
        let dir = tempfile::tempdir().unwrap();
        let e = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
        e.add_demo_account().unwrap();
        let all = suggestions(&e, 10).unwrap();
        eprintln!("{all:#?}");
        if let Some(first) = all.first() {
            dismiss(&e, &first.key).unwrap();
            assert!(!suggestions(&e, 10)
                .unwrap()
                .iter()
                .any(|s| s.key == first.key));
        }
        e.set_ui_state("bt_suggestions".into(), "0".into()).unwrap();
        assert!(suggestions(&e, 10).unwrap().is_empty());
    }
}
