//! Postausgang: Mails, die erst später rausgehen. Das trägt zwei Funktionen:
//! „Senden rückgängig“ (ein paar Sekunden Bedenkzeit) und „Später senden“ (zu einem gewählten Zeitpunkt).
//! Gesendet wird, solange die App läuft; beim nächsten Start holt sie Überfälliges nach.

use chrono::{Datelike, Duration, Local, LocalResult, NaiveDate, NaiveTime, TimeZone, Weekday};
use serde_json::{json, Value};

use crate::error::{Mail42Error, Result};
use crate::model::{Draft, DraftAttachment, DraftKind, LaterOption, OutboxEntry};
use crate::store::Store;

const KEY: &str = "outbox";
const UNDO_KEY: &str = "undo_send_seconds";
/// Nach einem Fehlschlag (kein Netz, Server lehnt ab) versucht es Mail42 so viel später noch einmal.
const RETRY_SECONDS: i64 = 300;

pub(crate) struct Waiting {
    pub id: i64,
    pub due: i64,
    pub undo: bool,
    pub error: String,
    pub draft: Draft,
    /// Message-ID der Ursprungsmail (Antwort/Weiterleiten): Bekommt sie beim Abgleich eine neue Nummer,
    /// findet der Postausgang sie darüber wieder (Kai 14.12.2026, „Nicht gefunden: Nachricht …“).
    pub original_mid: String,
}

fn kind_name(kind: &DraftKind) -> &'static str {
    match kind {
        DraftKind::New => "new",
        DraftKind::Reply => "reply",
        DraftKind::ReplyAll => "reply_all",
        DraftKind::Forward => "forward",
        DraftKind::Edit => "edit",
    }
}

fn kind_of(name: &str) -> DraftKind {
    match name {
        "reply" => DraftKind::Reply,
        "reply_all" => DraftKind::ReplyAll,
        "forward" => DraftKind::Forward,
        "edit" => DraftKind::Edit,
        _ => DraftKind::New,
    }
}

fn to_json(w: &Waiting) -> Value {
    let d = &w.draft;
    json!({
        "id": w.id, "due": w.due, "undo": w.undo, "error": w.error, "original_mid": w.original_mid,
        "account_id": d.account_id, "kind": kind_name(&d.kind), "original_id": d.original_id,
        "to": d.to, "cc": d.cc, "bcc": d.bcc, "subject": d.subject, "body": d.body,
        "history_label": d.history_label, "history_text": d.history_text, "draft_id": d.draft_id, "body_html": d.body_html,
        "attachments": d.attachments.iter().map(|a| json!({
            "name": a.name, "path": a.path, "original_index": a.original_index, "size_label": a.size_label,
        })).collect::<Vec<_>>(),
    })
}

fn from_json(v: &Value) -> Option<Waiting> {
    let text = |key: &str| {
        v.get(key)
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string()
    };
    let number = |key: &str| v.get(key).and_then(Value::as_i64).unwrap_or_default();
    let attachments = v
        .get("attachments")
        .and_then(Value::as_array)
        .map(|list| {
            list.iter()
                .map(|a| DraftAttachment {
                    name: a
                        .get("name")
                        .and_then(Value::as_str)
                        .unwrap_or_default()
                        .to_string(),
                    path: a
                        .get("path")
                        .and_then(Value::as_str)
                        .unwrap_or_default()
                        .to_string(),
                    original_index: a
                        .get("original_index")
                        .and_then(Value::as_i64)
                        .unwrap_or(-1) as i32,
                    size_label: a
                        .get("size_label")
                        .and_then(Value::as_str)
                        .unwrap_or_default()
                        .to_string(),
                })
                .collect()
        })
        .unwrap_or_default();
    Some(Waiting {
        id: v.get("id")?.as_i64()?,
        due: number("due"),
        undo: v.get("undo").and_then(Value::as_bool).unwrap_or(false),
        error: text("error"),
        original_mid: text("original_mid"),
        draft: Draft {
            account_id: number("account_id"),
            kind: kind_of(&text("kind")),
            original_id: number("original_id"),
            to: text("to"),
            cc: text("cc"),
            bcc: text("bcc"),
            subject: text("subject"),
            body: text("body"),
            attachments,
            history_label: text("history_label"),
            history_text: text("history_text"),
            draft_id: number("draft_id"),
            body_html: text("body_html"),
        },
    })
}

pub(crate) fn all(store: &Store) -> Vec<Waiting> {
    let Some(raw) = store.setting(KEY) else {
        return Vec::new();
    };
    let mut list: Vec<Waiting> = serde_json::from_str::<Vec<Value>>(&raw)
        .unwrap_or_default()
        .iter()
        .filter_map(from_json)
        .collect();
    list.sort_by_key(|w| w.due);
    list
}

fn write(store: &Store, list: &[Waiting]) -> Result<()> {
    let raw = Value::Array(list.iter().map(to_json).collect()).to_string();
    store.set_setting(KEY, &raw)
}

/// Legt die Mail in den Postausgang. Sie geht frühestens zum Zeitpunkt `due` (Unix-Sekunden) raus.
pub(crate) fn add(store: &Store, draft: Draft, due: i64, undo: bool) -> Result<OutboxEntry> {
    if draft.to.trim().is_empty() && draft.cc.trim().is_empty() && draft.bcc.trim().is_empty() {
        return Err(Mail42Error::InvalidInput(
            "Bitte mindestens einen Empfänger eintragen.".into(),
        ));
    }
    let mut list = all(store);
    let id = list.iter().map(|w| w.id).max().unwrap_or(0) + 1;
    let original_mid = if draft.original_id != 0 { store.message_id_header(draft.original_id) } else { String::new() };
    list.push(Waiting {
        id,
        due,
        undo,
        error: String::new(),
        draft,
        original_mid,
    });
    write(store, &list)?;
    let entry = entry(
        list.last().expect("gerade angehängt"),
        Local::now().timestamp(),
    );
    Ok(entry)
}

/// Nimmt die Mail wieder aus dem Postausgang und gibt sie zum Weiterschreiben zurück.
pub(crate) fn take(store: &Store, id: i64) -> Result<Draft> {
    let mut list = all(store);
    let at = list.iter().position(|w| w.id == id).ok_or_else(|| {
        Mail42Error::InvalidInput(
            "Diese Mail ist schon gesendet und lässt sich nicht mehr zurückholen.".into(),
        )
    })?;
    let waiting = list.remove(at);
    write(store, &list)?;
    Ok(waiting.draft)
}

/// Die Mails, die jetzt dran sind. Sie bleiben im Postausgang, bis [`done`] oder [`failed`] gemeldet wird.
pub(crate) fn due(store: &Store, now: i64) -> Vec<Waiting> {
    all(store).into_iter().filter(|w| w.due <= now).collect()
}

pub(crate) fn done(store: &Store, id: i64) -> Result<()> {
    let mut list = all(store);
    list.retain(|w| w.id != id);
    write(store, &list)
}

pub(crate) fn failed(store: &Store, id: i64, error: &str, now: i64) -> Result<()> {
    retry_in(store, id, error, now + RETRY_SECONDS)
}

/// Kein Netz: Die Mail bleibt im Postausgang und ist in einer Minute wieder dran (oder sofort, wenn die App
/// merkt, dass das Netz zurück ist).
pub(crate) fn offline(store: &Store, id: i64, error: &str, now: i64) -> Result<()> {
    retry_in(store, id, error, now + 60)
}

fn retry_in(store: &Store, id: i64, error: &str, due: i64) -> Result<()> {
    let mut list = all(store);
    if let Some(w) = list.iter_mut().find(|w| w.id == id) {
        w.error = error.to_string();
        w.due = due;
        w.undo = false;
    }
    write(store, &list)
}

/// Vorziehen: Die Mail ist sofort dran.
pub(crate) fn hurry(store: &Store, id: i64, now: i64) -> Result<()> {
    let mut list = all(store);
    if let Some(w) = list.iter_mut().find(|w| w.id == id) {
        w.due = now;
    }
    write(store, &list)
}

fn local(ts: i64) -> chrono::DateTime<Local> {
    match Local.timestamp_opt(ts, 0) {
        LocalResult::Single(t) | LocalResult::Ambiguous(t, _) => t,
        LocalResult::None => Local::now(),
    }
}

/// „Heute um 18:00“, „Morgen um 08:00“, sonst „Mo., 07.12. um 08:00“.
pub(crate) fn due_label(due: i64, now: i64) -> String {
    let (d, n) = (local(due), local(now));
    let time = d.format("%H:%M");
    let days = (d.date_naive() - n.date_naive()).num_days();
    match days {
        0 if due - now < 90 => "gleich".to_string(),
        0 => format!("Heute um {time}"),
        1 => format!("Morgen um {time}"),
        _ => {
            let day = match d.weekday() {
                Weekday::Mon => "Mo.",
                Weekday::Tue => "Di.",
                Weekday::Wed => "Mi.",
                Weekday::Thu => "Do.",
                Weekday::Fri => "Fr.",
                Weekday::Sat => "Sa.",
                Weekday::Sun => "So.",
            };
            format!("{day}, {} um {time}", d.format("%d.%m."))
        }
    }
}

pub(crate) fn entry(w: &Waiting, now: i64) -> OutboxEntry {
    OutboxEntry {
        id: w.id,
        account_id: w.draft.account_id,
        to: w.draft.to.clone(),
        subject: if w.draft.subject.trim().is_empty() {
            "(Kein Betreff)".into()
        } else {
            w.draft.subject.clone()
        },
        due: w.due,
        due_label: due_label(w.due, now),
        undo: w.undo,
        error: w.error.clone(),
    }
}

fn at(date: NaiveDate, hour: u32) -> i64 {
    let naive = date.and_time(NaiveTime::from_hms_opt(hour, 0, 0).expect("volle Stunde"));
    match Local.from_local_datetime(&naive) {
        LocalResult::Single(t) | LocalResult::Ambiguous(t, _) => t.timestamp(),
        LocalResult::None => naive.and_utc().timestamp(),
    }
}

/// Die Vorschläge für „Später senden“, passend zur Uhrzeit.
pub(crate) fn options(now: i64) -> Vec<LaterOption> {
    let n = local(now);
    let today = n.date_naive();
    let mut out = vec![LaterOption {
        label: "In einer Stunde".into(),
        at: now + 3600,
    }];
    let mut push = |label: String, ts: i64| {
        if ts > now + 1800 {
            out.push(LaterOption { label, at: ts });
        }
    };
    push("Heute um 14:00".into(), at(today, 14));
    push("Heute um 18:00".into(), at(today, 18));
    let tomorrow = today + Duration::days(1);
    push("Morgen um 08:00".into(), at(tomorrow, 8));
    let mut monday = tomorrow + Duration::days(1);
    while monday.weekday() != Weekday::Mon {
        monday += Duration::days(1);
    }
    push("Montag um 08:00".into(), at(monday, 8));
    out
}

/// Bedenkzeit nach „Senden“ in Sekunden, 0 = sofort senden.
pub(crate) fn undo_seconds(store: &Store) -> u32 {
    store
        .setting(UNDO_KEY)
        .and_then(|s| s.parse::<u32>().ok())
        .map(|s| s.min(60))
        .unwrap_or(10)
}

pub(crate) fn set_undo_seconds(store: &Store, seconds: u32) -> Result<()> {
    store.set_setting(UNDO_KEY, &seconds.min(60).to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn options_are_in_the_future_and_end_with_monday() {
        let now = at(NaiveDate::from_ymd_opt(2026, 12, 1).unwrap(), 16); // Dienstag, 16 Uhr
        let list = options(now);
        let labels: Vec<&str> = list.iter().map(|o| o.label.as_str()).collect();
        assert_eq!(
            labels,
            [
                "In einer Stunde",
                "Heute um 18:00",
                "Morgen um 08:00",
                "Montag um 08:00"
            ]
        );
        assert!(list.iter().all(|o| o.at > now));
        assert_eq!(due_label(list[1].at, now), "Heute um 18:00");
        assert_eq!(due_label(list[2].at, now), "Morgen um 08:00");
        assert_eq!(due_label(list[3].at, now), "Mo., 07.12. um 08:00");
        assert_eq!(due_label(now + 10, now), "gleich");
    }
}
