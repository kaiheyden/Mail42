//! Deep Thought und der eingebaute Kalender: Werkzeuge, mit denen Claude Termine nachschlagen, anlegen,
//! ändern und löschen kann. Anlegen, Ändern und Löschen führt Mail42 erst aus, wenn der Nutzer es bestätigt.

use chrono::{Datelike, Duration, Local, NaiveDate, NaiveDateTime, TimeZone};
use serde_json::{json, Value};

use crate::engine::MailEngine;
use crate::mcp::Tool;
use crate::model::{CalendarEvent, RepeatRule};

pub(crate) const LIST: &str = "kalender_termine";
pub(crate) const SEARCH: &str = "kalender_suchen";
pub(crate) const CREATE: &str = "kalender_termin_anlegen";
pub(crate) const CHANGE: &str = "kalender_termin_aendern";
pub(crate) const DELETE: &str = "kalender_termin_loeschen";

const WEEKDAYS: [&str; 7] = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"];

/// Gehört das Werkzeug zum eingebauten Kalender (statt zum Postfach-Server)?
pub(crate) fn is_local(tool: &str) -> bool {
    tool.starts_with("kalender_")
}

/// Ändert es etwas? Dann fragt Mail42 vorher.
pub(crate) fn needs_confirmation(tool: &str) -> bool {
    tool == CREATE || tool == CHANGE || tool == DELETE
}

/// Ein Satz für die Systemanweisung: welcher Tag heute ist, damit „morgen“ und „nächsten Dienstag“ stimmen.
pub(crate) fn today_line() -> String {
    let now = Local::now();
    format!(
        "Jetzt ist {} {}, {} Uhr (deutsche Zeit).",
        long_weekday(now.date_naive()),
        now.format("%d.%m.%Y"),
        now.format("%H:%M")
    )
}

pub(crate) const HINT: &str = "Du hast außerdem den Kalender von Mail42: Termine ansehen (kalender_termine), suchen (kalender_suchen), anlegen, ändern und löschen. Zeiten gibst du als 2026-12-05T14:00 an, ganztägige Termine als 2026-12-05. Prüfe vor einem neuen Termin, ob die Zeit frei ist, und nenne Überschneidungen. Anlegen, Ändern und Löschen fragt Mail42 vorher beim Nutzer nach; rufe das auf, wenn der Nutzer einen Termin will, und frag nicht zusätzlich selbst. Einladungen an andere verschickst du nicht.";

pub(crate) fn tools() -> Vec<Tool> {
    let time = json!({ "type": "string", "description": "2026-12-05T14:00, oder 2026-12-05 für ganztägig" });
    vec![
        Tool {
            name: LIST.into(),
            description: "Termine im Kalender von Mail42 in einem Zeitraum (höchstens 62 Tage). Liefert pro Termin Nummer, Zeit, Titel, Ort und Kalender.".into(),
            schema: json!({
                "type": "object",
                "properties": {
                    "von": { "type": "string", "description": "Erster Tag, 2026-12-05" },
                    "bis": { "type": "string", "description": "Letzter Tag (einschließlich), 2026-12-11" }
                },
                "required": ["von", "bis"]
            }),
        },
        Tool {
            name: SEARCH.into(),
            description: "Sucht Termine nach Titel, Ort, Notizen und Teilnehmern. Bevorstehende zuerst.".into(),
            schema: json!({
                "type": "object",
                "properties": { "text": { "type": "string" } },
                "required": ["text"]
            }),
        },
        Tool {
            name: CREATE.into(),
            description: "Legt einen Termin im Kalender an (Mail42 fragt vorher beim Nutzer nach).".into(),
            schema: json!({
                "type": "object",
                "properties": {
                    "titel": { "type": "string" },
                    "beginn": time,
                    "ende": { "type": "string", "description": "Wie beginn. Fehlt es, dauert der Termin eine Stunde (ganztägig: ein Tag)." },
                    "ort": { "type": "string" },
                    "notiz": { "type": "string" },
                    "erinnerung_minuten": { "type": "integer", "description": "Minuten vorher erinnern; weglassen = Standard" }
                },
                "required": ["titel", "beginn"]
            }),
        },
        Tool {
            name: CHANGE.into(),
            description: "Ändert einen Termin (Nummer aus kalender_termine). Nur angegebene Felder ändern sich; neuer Beginn ohne Ende verschiebt den Termin mit gleicher Dauer. Mail42 fragt vorher nach.".into(),
            schema: json!({
                "type": "object",
                "properties": {
                    "nummer": { "type": "integer" },
                    "titel": { "type": "string" },
                    "beginn": time,
                    "ende": { "type": "string" },
                    "ort": { "type": "string" },
                    "notiz": { "type": "string" }
                },
                "required": ["nummer"]
            }),
        },
        Tool {
            name: DELETE.into(),
            description: "Löscht einen Termin (Nummer aus kalender_termine). Mail42 fragt vorher nach.".into(),
            schema: json!({
                "type": "object",
                "properties": { "nummer": { "type": "integer" } },
                "required": ["nummer"]
            }),
        },
    ]
}

fn text(args: &Value, key: &str) -> Option<String> {
    args.get(key)
        .and_then(|v| v.as_str())
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

fn number(args: &Value, key: &str) -> Option<i64> {
    match args.get(key) {
        Some(Value::Number(n)) => n.as_i64(),
        Some(Value::String(s)) => s.trim().parse().ok(),
        _ => None,
    }
}

/// „2026-12-05T14:00“ (auch mit Leerzeichen oder Sekunden) oder „2026-12-05“ (dann ganztägig).
fn parse_time(value: &str) -> Option<(NaiveDateTime, bool)> {
    let v = value.trim().trim_end_matches('Z');
    for f in [
        "%Y-%m-%dT%H:%M:%S",
        "%Y-%m-%dT%H:%M",
        "%Y-%m-%d %H:%M:%S",
        "%Y-%m-%d %H:%M",
    ] {
        if let Ok(t) = NaiveDateTime::parse_from_str(v, f) {
            return Some((t, false));
        }
    }
    let d = NaiveDate::parse_from_str(v, "%Y-%m-%d").ok()?;
    Some((d.and_hms_opt(12, 0, 0)?, true))
}

fn stamp(t: NaiveDateTime) -> i64 {
    Local
        .from_local_datetime(&t)
        .earliest()
        .map(|t| t.timestamp())
        .unwrap_or_else(|| t.and_utc().timestamp())
}

fn local(ts: i64) -> NaiveDateTime {
    Local
        .timestamp_opt(ts, 0)
        .single()
        .map(|t| t.naive_local())
        .unwrap_or_default()
}

fn long_weekday(d: NaiveDate) -> &'static str {
    [
        "Montag",
        "Dienstag",
        "Mittwoch",
        "Donnerstag",
        "Freitag",
        "Samstag",
        "Sonntag",
    ][d.weekday().num_days_from_monday() as usize]
}

fn line(e: &CalendarEvent) -> String {
    let start = local(e.start);
    let mut s = format!(
        "Nummer {} · {} {} · {} · {}",
        e.id,
        WEEKDAYS[start.weekday().num_days_from_monday() as usize],
        start.format("%d.%m.%Y"),
        if e.all_day {
            "ganztägig".to_string()
        } else {
            e.time_label.clone()
        },
        if e.title.is_empty() {
            "(ohne Titel)"
        } else {
            &e.title
        }
    );
    if !e.location.is_empty() {
        s.push_str(&format!(" · Ort: {}", e.location));
    }
    if !e.calendar_name.is_empty() {
        s.push_str(&format!(" · Kalender: {}", e.calendar_name));
    }
    if !e.repeat_label.is_empty() {
        s.push_str(&format!(" · {}", e.repeat_label));
    }
    if !e.organizer.is_empty() {
        s.push_str(&format!(" · eingeladen von {}", e.organizer));
    }
    if !e.notes.is_empty() {
        let n: String = e.notes.chars().take(200).collect();
        s.push_str(&format!(" · Notiz: {}", n.replace('\n', " ")));
    }
    s
}

/// Führt ein Kalender-Werkzeug aus. Fehler gehen als Text an die KI zurück.
pub(crate) fn run(engine: &MailEngine, tool: &str, args: &Value) -> Result<String, String> {
    let e = |x: crate::error::Mail42Error| x.to_string();
    match tool {
        LIST => {
            let from = text(args, "von")
                .and_then(|v| NaiveDate::parse_from_str(&v, "%Y-%m-%d").ok())
                .ok_or("„von“ fehlt oder ist kein Datum wie 2026-12-05.")?;
            let to = text(args, "bis")
                .and_then(|v| NaiveDate::parse_from_str(&v, "%Y-%m-%d").ok())
                .unwrap_or(from);
            let to = to.max(from).min(from + Duration::days(61));
            let days = crate::calendar::by_day(&engine.store(), from, to + Duration::days(1))
                .map_err(e)?;
            let lines: Vec<String> = days
                .iter()
                .flat_map(|(_, events)| events.iter().map(line))
                .collect();
            Ok(if lines.is_empty() {
                format!(
                    "Keine Termine vom {} bis {}.",
                    from.format("%d.%m.%Y"),
                    to.format("%d.%m.%Y")
                )
            } else {
                lines.join("\n")
            })
        }
        SEARCH => {
            let q = text(args, "text").ok_or("Suchtext fehlt.")?;
            let found = engine.search_events(q, 20).map_err(e)?;
            Ok(if found.is_empty() {
                "Nichts gefunden.".into()
            } else {
                found.iter().map(line).collect::<Vec<_>>().join("\n")
            })
        }
        CREATE => {
            let title = text(args, "titel").ok_or("Titel fehlt.")?;
            let (start, all_day) = text(args, "beginn")
                .and_then(|v| parse_time(&v))
                .ok_or("Beginn fehlt oder ist keine Zeit wie 2026-12-05T14:00.")?;
            let end = text(args, "ende")
                .and_then(|v| parse_time(&v))
                .map(|(t, _)| t)
                .filter(|t| *t >= start)
                .unwrap_or(if all_day {
                    start
                } else {
                    start + Duration::hours(1)
                });
            let mut draft = engine.new_event(stamp(start)).map_err(e)?;
            draft.title = title;
            draft.start = stamp(start);
            draft.end = stamp(end);
            draft.all_day = all_day;
            draft.location = text(args, "ort").unwrap_or_default();
            draft.notes = text(args, "notiz").unwrap_or_default();
            if let Some(m) = number(args, "erinnerung_minuten") {
                draft.reminder_minutes = m.clamp(-1, 40_320) as i32;
            }
            let id = engine.save_event(draft).map_err(e)?;
            Ok(format!("Termin eingetragen (Nummer {id})."))
        }
        CHANGE => {
            let id = number(args, "nummer").ok_or("Nummer des Termins fehlt.")?;
            let mut draft = engine.edit_event(id).map_err(e)?;
            if !draft.organizer.is_empty() {
                return Err(format!(
                    "Diesen Termin hat {} angesetzt; ändern kann ihn nur, wer eingeladen hat.",
                    draft.organizer
                ));
            }
            if draft.repeat != RepeatRule::None || draft.series_id != 0 {
                return Err(
                    "Das ist ein Serientermin. Den ändert der Nutzer bitte selbst im Kalender."
                        .into(),
                );
            }
            if let Some(t) = text(args, "titel") {
                draft.title = t;
            }
            if let Some(o) = text(args, "ort") {
                draft.location = o;
            }
            if let Some(n) = text(args, "notiz") {
                draft.notes = n;
            }
            let length = draft.end - draft.start;
            if let Some((start, all_day)) = text(args, "beginn").and_then(|v| parse_time(&v)) {
                draft.start = stamp(start);
                draft.all_day = all_day;
                draft.end = draft.start + length.max(0);
            }
            if let Some((end, _)) = text(args, "ende").and_then(|v| parse_time(&v)) {
                draft.end = stamp(end).max(draft.start);
            }
            engine.save_event(draft).map_err(e)?;
            Ok("Termin geändert.".into())
        }
        DELETE => {
            let id = number(args, "nummer").ok_or("Nummer des Termins fehlt.")?;
            let draft = engine.edit_event(id).map_err(e)?;
            if draft.repeat != RepeatRule::None || draft.series_id != 0 {
                return Err(
                    "Das ist ein Serientermin. Den löscht der Nutzer bitte selbst im Kalender."
                        .into(),
                );
            }
            engine.delete_event(id).map_err(e)?;
            Ok("Termin gelöscht.".into())
        }
        _ => Err(format!("Unbekanntes Werkzeug {tool}.")),
    }
}

fn when(args: &Value) -> String {
    let fmt = |v: String| match parse_time(&v) {
        Some((t, true)) => format!(
            "{} {} (ganztägig)",
            long_weekday(t.date()),
            t.format("%d.%m.%Y")
        ),
        Some((t, false)) => format!(
            "{} {}, {} Uhr",
            long_weekday(t.date()),
            t.format("%d.%m.%Y"),
            t.format("%H:%M")
        ),
        None => v,
    };
    let mut s = text(args, "beginn").map(fmt).unwrap_or_default();
    if let Some((end, false)) = text(args, "ende").and_then(|v| parse_time(&v)) {
        if !s.is_empty() {
            s.push_str(&format!(" bis {} Uhr", end.format("%H:%M")));
        }
    }
    s
}

/// Ein Satz für die Rückfrage, z. B. „Termin eintragen: Baustelle Müller, Freitag 05.12.2026, 14:00 Uhr bis 15:00 Uhr“.
pub(crate) fn describe(engine: &MailEngine, tool: &str, args: &Value) -> String {
    let existing = number(args, "nummer")
        .and_then(|id| engine.edit_event(id).ok())
        .map(|d| {
            let t = local(d.start);
            format!(
                "„{}“ am {} {}",
                if d.title.is_empty() {
                    "(ohne Titel)".to_string()
                } else {
                    d.title
                },
                t.format("%d.%m.%Y"),
                if d.all_day {
                    String::new()
                } else {
                    format!("um {} Uhr", t.format("%H:%M"))
                }
            )
            .trim()
            .to_string()
        })
        .unwrap_or_else(|| "diesen Termin".into());
    match tool {
        CREATE => {
            let mut s = format!(
                "Termin eintragen: {}",
                text(args, "titel").unwrap_or_else(|| "(ohne Titel)".into())
            );
            let w = when(args);
            if !w.is_empty() {
                s.push_str(&format!(", {w}"));
            }
            if let Some(o) = text(args, "ort") {
                s.push_str(&format!(", Ort: {o}"));
            }
            s
        }
        CHANGE => {
            let mut parts = Vec::new();
            if let Some(t) = text(args, "titel") {
                parts.push(format!("Titel „{t}“"));
            }
            let w = when(args);
            if !w.is_empty() {
                parts.push(format!("neu: {w}"));
            }
            if let Some(o) = text(args, "ort") {
                parts.push(format!("Ort: {o}"));
            }
            if parts.is_empty() {
                format!("Termin {existing} ändern")
            } else {
                format!("Termin {existing} ändern: {}", parts.join(", "))
            }
        }
        DELETE => format!("Termin {existing} löschen"),
        _ => tool.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_times_and_dates() {
        let (t, all) = parse_time("2026-12-05T14:00").unwrap();
        assert!(!all);
        assert_eq!(t.format("%H:%M").to_string(), "14:00");
        let (_, all) = parse_time("2026-12-05").unwrap();
        assert!(all);
        assert!(parse_time("morgen").is_none());
    }

    #[test]
    fn big_thought_enters_moves_and_deletes_an_appointment() {
        let dir = tempfile::tempdir().unwrap();
        let e = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
        let made = run(
            &e,
            CREATE,
            &json!({ "titel": "Baustelle Müller", "beginn": "2031-03-04T14:00", "ort": "Bad Vilbel" }),
        )
        .unwrap();
        let id: i64 = made
            .trim_end_matches(").")
            .rsplit(' ')
            .next()
            .unwrap()
            .parse()
            .unwrap();
        let list = run(
            &e,
            LIST,
            &json!({ "von": "2031-03-04", "bis": "2031-03-04" }),
        )
        .unwrap();
        assert!(
            list.contains("Baustelle Müller") && list.contains("14:00"),
            "{list}"
        );
        assert!(describe(
            &e,
            CHANGE,
            &json!({ "nummer": id, "beginn": "2031-03-05T09:00" })
        )
        .contains("Baustelle Müller"));
        run(
            &e,
            CHANGE,
            &json!({ "nummer": id, "beginn": "2031-03-05T09:00" }),
        )
        .unwrap();
        let moved = run(
            &e,
            LIST,
            &json!({ "von": "2031-03-05", "bis": "2031-03-05" }),
        )
        .unwrap();
        assert!(moved.contains("09:00–10:00"), "{moved}");
        run(&e, DELETE, &json!({ "nummer": id })).unwrap();
        let gone = run(
            &e,
            LIST,
            &json!({ "von": "2031-03-01", "bis": "2031-03-31" }),
        )
        .unwrap();
        assert!(gone.starts_with("Keine Termine"), "{gone}");
    }

    #[test]
    fn only_changes_need_a_yes() {
        assert!(needs_confirmation(CREATE));
        assert!(needs_confirmation(CHANGE));
        assert!(needs_confirmation(DELETE));
        assert!(!needs_confirmation(LIST));
        assert!(!needs_confirmation(SEARCH));
        assert!(is_local(LIST) && !is_local("send_email"));
    }
}
