//! Kalender: Termine lesen und schreiben (iCalendar), Wiederholungen ausrechnen,
//! Monatsansicht und Agenda für die Oberfläche bauen, Einladungen aus Mails erkennen.
//!
//! Zeiten: Termine mit Uhrzeit liegen als Unix-Zeit (UTC) im Speicher. Ganztägige Termine
//! liegen als Mitternacht UTC ihres ersten Tages und des Tages nach ihrem letzten Tag,
//! damit sie in jeder Zeitzone am selben Datum stehen.

use chrono::{
    DateTime, Datelike, Duration, Local, NaiveDate, NaiveDateTime, NaiveTime, TimeZone, Timelike,
    Utc, Weekday,
};
use mail_parser::MimeHeaders as _;
use rusqlite::{params, OptionalExtension};

use crate::error::{Mail42Error, Result};
use crate::model::{
    AgendaDay, Attendee, CalendarDay, CalendarEvent, CalendarInfo, CalendarMonth, CalendarWeek,
    EventDraft, EventHint, Reminder, ReminderChoice, RepeatRule, TimedEvent, WeekDay,
};
use crate::store::Store;

const WEEKDAYS: [&str; 7] = [
    "Montag",
    "Dienstag",
    "Mittwoch",
    "Donnerstag",
    "Freitag",
    "Samstag",
    "Sonntag",
];
const WEEKDAYS_SHORT: [&str; 7] = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"];
const MONTHS: [&str; 12] = [
    "Januar",
    "Februar",
    "März",
    "April",
    "Mai",
    "Juni",
    "Juli",
    "August",
    "September",
    "Oktober",
    "November",
    "Dezember",
];

/// Farben für neue Kalender, der Reihe nach.
pub(crate) const COLORS: [&str; 6] = [
    "#3B82F6", "#22A06B", "#E0719A", "#E8833A", "#8E4EC6", "#0FA3B1",
];

// ---------- Datenmodell ----------

#[derive(Debug, Clone, Default, PartialEq)]
pub(crate) struct Person {
    pub name: String,
    pub email: String,
    /// `ACCEPTED`, `TENTATIVE`, `DECLINED`, `NEEDS-ACTION` oder leer.
    pub status: String,
}

impl Person {
    pub fn display(&self) -> String {
        if self.name.is_empty() {
            self.email.clone()
        } else {
            self.name.clone()
        }
    }
}

#[derive(Debug, Clone, Default)]
pub(crate) struct Ev {
    pub uid: String,
    pub title: String,
    pub start: i64,
    pub end: i64,
    pub all_day: bool,
    pub location: String,
    pub notes: String,
    pub organizer: Person,
    pub attendees: Vec<Person>,
    pub rrule: String,
    pub exdates: Vec<i64>,
    pub sequence: i64,
    pub cancelled: bool,
    /// Bei einer Ausnahme innerhalb einer Serie: der ursprüngliche Zeitpunkt dieses einen Vorkommens.
    pub recurrence_id: Option<i64>,
    /// Erinnerung: so viele Minuten vor Beginn. `None` = keine.
    pub reminder: Option<i64>,
}

#[derive(Debug, Clone, Default)]
pub(crate) struct Ics {
    /// `REQUEST`, `CANCEL`, `REPLY`, `PUBLISH` oder leer.
    pub method: String,
    pub events: Vec<Ev>,
}

/// Ein gespeicherter Termin samt dem, was der Abgleich mit dem Server braucht.
#[derive(Debug, Clone, Default)]
pub(crate) struct Stored {
    pub id: i64,
    pub calendar_id: i64,
    pub ev: Ev,
    /// `accepted`, `tentative`, `declined` oder leer.
    pub my_status: String,
    pub href: String,
    pub etag: String,
    pub calendar_name: String,
    pub color: String,
    /// Der Termin, wie er vom Server kam. Was Mail42 nicht kennt (Erinnerungen, Ausnahmen), bleibt so beim Ändern erhalten.
    pub raw: String,
    /// Bei einer Ausnahme: die Kennung der Serie, zu der sie gehört.
    pub override_of: String,
}

// ---------- Zeilen lesen (iCalendar und vCard haben dieselbe Form) ----------

/// Eine Inhaltszeile: `NAME;PARAM=WERT:INHALT`.
#[derive(Debug, Clone, Default)]
pub(crate) struct Line {
    pub name: String,
    pub params: Vec<(String, String)>,
    pub value: String,
}

impl Line {
    pub fn param(&self, key: &str) -> Option<&str> {
        self.params
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case(key))
            .map(|(_, v)| v.as_str())
    }
}

/// Zerlegt den Text in Zeilen und fügt umbrochene Zeilen wieder zusammen.
pub(crate) fn lines(text: &str) -> Vec<Line> {
    let mut joined: Vec<String> = vec![];
    for raw in text.split('\n') {
        let raw = raw.strip_suffix('\r').unwrap_or(raw);
        if (raw.starts_with(' ') || raw.starts_with('\t')) && !joined.is_empty() {
            let last = joined.last_mut().expect("nicht leer");
            last.push_str(&raw[1..]);
        } else if !raw.is_empty() {
            joined.push(raw.to_string());
        }
    }
    joined.iter().filter_map(|l| parse_line(l)).collect()
}

fn parse_line(line: &str) -> Option<Line> {
    // Der erste Doppelpunkt außerhalb von Anführungszeichen trennt Kopf und Inhalt.
    let mut quoted = false;
    let mut split = None;
    for (i, c) in line.char_indices() {
        match c {
            '"' => quoted = !quoted,
            ':' if !quoted => {
                split = Some(i);
                break;
            }
            _ => {}
        }
    }
    let split = split?;
    let (head, value) = (&line[..split], &line[split + 1..]);
    let mut parts: Vec<String> = vec![];
    let mut current = String::new();
    quoted = false;
    for c in head.chars() {
        match c {
            '"' => quoted = !quoted,
            ';' if !quoted => parts.push(std::mem::take(&mut current)),
            _ => current.push(c),
        }
    }
    parts.push(current);
    let mut name = parts.remove(0).to_ascii_uppercase();
    // vCards von Apple stellen gern eine Gruppe voran: `item1.EMAIL`.
    if let Some((_, rest)) = name.rsplit_once('.') {
        name = rest.to_string();
    }
    let params = parts
        .into_iter()
        .map(|p| match p.split_once('=') {
            Some((k, v)) => (k.to_ascii_uppercase(), v.to_string()),
            None => ("TYPE".to_string(), p),
        })
        .collect();
    Some(Line {
        name,
        params,
        value: value.to_string(),
    })
}

/// Macht aus `\n`, `\,` und `\;` wieder normalen Text.
pub(crate) fn unescape(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    let mut chars = value.chars();
    while let Some(c) = chars.next() {
        if c == '\\' {
            match chars.next() {
                Some('n') | Some('N') => out.push('\n'),
                Some(other) => out.push(other),
                None => {}
            }
        } else {
            out.push(c);
        }
    }
    out
}

pub(crate) fn escape(value: &str) -> String {
    value
        .replace('\\', "\\\\")
        .replace(';', "\\;")
        .replace(',', "\\,")
        .replace("\r\n", "\\n")
        .replace('\n', "\\n")
}

/// Bricht eine Zeile nach 75 Bytes um, wie es der Standard verlangt.
pub(crate) fn fold(line: &str, out: &mut String) {
    let mut width = 0;
    for c in line.chars() {
        if width + c.len_utf8() > 75 {
            out.push_str("\r\n ");
            width = 1;
        }
        out.push(c);
        width += c.len_utf8();
    }
    out.push_str("\r\n");
}

// ---------- iCalendar lesen ----------

fn local_ts(dt: NaiveDateTime) -> i64 {
    Local
        .from_local_datetime(&dt)
        .earliest()
        .map(|d| d.timestamp())
        .unwrap_or_else(|| dt.and_utc().timestamp())
}

fn local_naive(ts: i64) -> NaiveDateTime {
    Local
        .timestamp_opt(ts, 0)
        .single()
        .map(|d| d.naive_local())
        .unwrap_or_else(|| utc_naive(ts))
}

/// Der Tag (Ortszeit), an dem dieser Zeitpunkt liegt.
pub(crate) fn local_day(ts: i64) -> NaiveDate {
    local_naive(ts).date()
}

fn utc_naive(ts: i64) -> NaiveDateTime {
    DateTime::<Utc>::from_timestamp(ts, 0)
        .unwrap_or_default()
        .naive_utc()
}

fn midnight(date: NaiveDate) -> NaiveDateTime {
    date.and_time(NaiveTime::MIN)
}

/// Liest `20261202`, `20261202T090000Z` oder `20261202T090000` (Ortszeit).
/// Gibt die Zeit und zurück, ob es nur ein Datum war.
fn parse_time(value: &str) -> Option<(i64, bool)> {
    let v = value.trim();
    if v.len() == 8 {
        let d = NaiveDate::parse_from_str(v, "%Y%m%d").ok()?;
        return Some((midnight(d).and_utc().timestamp(), true));
    }
    let (body, utc) = match v.strip_suffix('Z') {
        Some(b) => (b, true),
        None => (v, false),
    };
    let dt = NaiveDateTime::parse_from_str(body, "%Y%m%dT%H%M%S").ok()?;
    Some(if utc {
        (dt.and_utc().timestamp(), false)
    } else {
        (local_ts(dt), false)
    })
}

/// Der Abstand einer Erinnerung, `-PT15M` oder `-P1D`, in Minuten vor Beginn. Erinnerungen nach Beginn zählen als „zum Beginn“.
fn parse_trigger(value: &str) -> Option<i64> {
    let v = value.trim();
    let (before, rest) = match v.strip_prefix('-') {
        Some(rest) => (true, rest),
        None => (false, v),
    };
    let seconds = parse_duration(rest)?;
    Some(if before { seconds / 60 } else { 0 })
}

/// So steht eine Erinnerung im Termin.
fn trigger(minutes: i64) -> String {
    let m = minutes.max(0);
    if m > 0 && m % 1440 == 0 {
        format!("-P{}D", m / 1440)
    } else if m > 0 && m % 60 == 0 {
        format!("-PT{}H", m / 60)
    } else {
        format!("-PT{m}M")
    }
}

/// `PT1H30M`, `P1D`, `P1W` in Sekunden.
fn parse_duration(value: &str) -> Option<i64> {
    let v = value.trim().trim_start_matches('+');
    let v = v.strip_prefix('P')?;
    let mut total = 0i64;
    let mut number = String::new();
    let mut time = false;
    for c in v.chars() {
        match c {
            'T' => time = true,
            '0'..='9' => number.push(c),
            unit => {
                let n: i64 = number.parse().ok()?;
                number.clear();
                total += n * match (unit, time) {
                    ('W', _) => 7 * 86_400,
                    ('D', _) => 86_400,
                    ('H', true) => 3_600,
                    ('M', true) => 60,
                    ('S', true) => 1,
                    _ => return None,
                };
            }
        }
    }
    Some(total)
}

fn person(line: &Line) -> Person {
    let email = line
        .value
        .trim()
        .trim_start_matches("mailto:")
        .trim_start_matches("MAILTO:")
        .to_lowercase();
    Person {
        name: line.param("CN").unwrap_or("").trim().to_string(),
        email,
        status: line.param("PARTSTAT").unwrap_or("").to_ascii_uppercase(),
    }
}

/// Liest alle Termine aus einem iCalendar-Text. Unlesbares wird übersprungen.
pub(crate) fn parse_ics(text: &str) -> Ics {
    let mut ics = Ics::default();
    let mut current: Option<Ev> = None;
    let mut duration: Option<i64> = None;
    let mut has_end = false;
    let mut depth = 0; // VALARM und Ähnliches innerhalb eines Termins: nur die Erinnerung zählt
    let mut alarm = false;
    for line in lines(text) {
        match (line.name.as_str(), line.value.to_ascii_uppercase().as_str()) {
            ("BEGIN", "VEVENT") => {
                current = Some(Ev::default());
                duration = None;
                has_end = false;
                depth = 0;
                continue;
            }
            ("END", "VEVENT") => {
                if let Some(mut ev) = current.take() {
                    if !has_end {
                        ev.end =
                            ev.start + duration.unwrap_or(if ev.all_day { 86_400 } else { 3_600 });
                    }
                    if ev.end < ev.start {
                        ev.end = ev.start;
                    }
                    if ev.all_day && ev.end == ev.start {
                        ev.end = ev.start + 86_400;
                    }
                    if !ev.uid.is_empty() && ev.start != 0 {
                        ics.events.push(ev);
                    }
                }
                continue;
            }
            ("BEGIN", kind) if current.is_some() => {
                depth += 1;
                alarm = depth == 1 && kind == "VALARM";
                continue;
            }
            ("END", _) if current.is_some() => {
                depth -= 1;
                alarm = false;
                continue;
            }
            ("METHOD", m) if current.is_none() => {
                ics.method = m.to_string();
                continue;
            }
            _ => {}
        }
        let Some(ev) = current.as_mut() else { continue };
        if depth > 0 {
            // Die erste Erinnerung mit Abstand zum Beginn zählt; feste Zeitpunkte und Abstände zum Ende nicht.
            if alarm
                && line.name == "TRIGGER"
                && ev.reminder.is_none()
                && !line
                    .param("VALUE")
                    .is_some_and(|v| v.eq_ignore_ascii_case("DATE-TIME"))
                && !line
                    .param("RELATED")
                    .is_some_and(|v| v.eq_ignore_ascii_case("END"))
            {
                ev.reminder = parse_trigger(&line.value);
            }
            continue;
        }
        match line.name.as_str() {
            "UID" => ev.uid = line.value.trim().to_string(),
            "SUMMARY" => ev.title = unescape(&line.value).trim().to_string(),
            "LOCATION" => ev.location = unescape(&line.value).trim().to_string(),
            "DESCRIPTION" => ev.notes = unescape(&line.value).trim().to_string(),
            "DTSTART" => {
                if let Some((ts, date)) = parse_time(&line.value) {
                    ev.start = ts;
                    ev.all_day = date;
                }
            }
            "DTEND" => {
                if let Some((ts, _)) = parse_time(&line.value) {
                    ev.end = ts;
                    has_end = true;
                }
            }
            "DURATION" => duration = parse_duration(&line.value),
            "RRULE" => ev.rrule = line.value.trim().to_ascii_uppercase(),
            "EXDATE" => {
                for part in line.value.split(',') {
                    if let Some((ts, _)) = parse_time(part) {
                        ev.exdates.push(ts);
                    }
                }
            }
            "SEQUENCE" => ev.sequence = line.value.trim().parse().unwrap_or(0),
            "STATUS" => ev.cancelled = line.value.trim().eq_ignore_ascii_case("CANCELLED"),
            "RECURRENCE-ID" => ev.recurrence_id = parse_time(&line.value).map(|(ts, _)| ts),
            "ORGANIZER" => ev.organizer = person(&line),
            "ATTENDEE" => ev.attendees.push(person(&line)),
            _ => {}
        }
    }
    ics
}

// ---------- iCalendar schreiben ----------

fn stamp(ts: i64) -> String {
    utc_naive(ts).format("%Y%m%dT%H%M%SZ").to_string()
}

fn date_stamp(ts: i64) -> String {
    utc_naive(ts).format("%Y%m%d").to_string()
}

fn person_line(kind: &str, p: &Person, with_status: bool) -> String {
    let mut line = kind.to_string();
    if !p.name.is_empty() {
        line.push_str(&format!(";CN=\"{}\"", p.name.replace('"', "")));
    }
    if with_status && !p.status.is_empty() {
        line.push_str(&format!(";PARTSTAT={}", p.status));
        if p.status == "NEEDS-ACTION" {
            line.push_str(";RSVP=TRUE");
        }
    }
    line.push_str(&format!(":mailto:{}", p.email));
    line
}

/// Schreibt einen Termin als iCalendar. `method` für Einladungen und Antworten (`REPLY`).
pub(crate) fn write_ics(ev: &Ev, method: Option<&str>, now: i64) -> String {
    write_calendar(&[ev], method, now)
}

/// Mehrere Termine in einer Datei: eine Serie mit ihren einzeln geänderten Terminen.
pub(crate) fn write_calendar(events: &[&Ev], method: Option<&str>, now: i64) -> String {
    let mut out = String::new();
    let mut put = |line: String| fold(&line, &mut out);
    put("BEGIN:VCALENDAR".into());
    put("VERSION:2.0".into());
    put("PRODID:-//Mail42//Kalender//DE".into());
    if let Some(m) = method {
        put(format!("METHOD:{m}"));
    }
    for ev in events {
        write_event(ev, method, now, &mut out);
    }
    fold("END:VCALENDAR", &mut out);
    out
}

/// Ein Termin als Block von `BEGIN:VEVENT` bis `END:VEVENT`.
fn write_event(ev: &Ev, method: Option<&str>, now: i64, out: &mut String) {
    let mut put = |line: String| fold(&line, out);
    put("BEGIN:VEVENT".into());
    put(format!("UID:{}", ev.uid));
    put(format!("DTSTAMP:{}", stamp(now)));
    if ev.all_day {
        put(format!("DTSTART;VALUE=DATE:{}", date_stamp(ev.start)));
        put(format!("DTEND;VALUE=DATE:{}", date_stamp(ev.end)));
    } else {
        put(format!("DTSTART:{}", stamp(ev.start)));
        put(format!("DTEND:{}", stamp(ev.end)));
    }
    // Ein einzeln geänderter Termin einer Serie: welches Vorkommen er ersetzt.
    if let Some(at) = ev.recurrence_id {
        if ev.all_day {
            put(format!("RECURRENCE-ID;VALUE=DATE:{}", date_stamp(at)));
        } else {
            put(format!("RECURRENCE-ID:{}", stamp(at)));
        }
    }
    put(format!("SUMMARY:{}", escape(&ev.title)));
    if !ev.location.is_empty() {
        put(format!("LOCATION:{}", escape(&ev.location)));
    }
    if !ev.notes.is_empty() {
        put(format!("DESCRIPTION:{}", escape(&ev.notes)));
    }
    if !ev.organizer.email.is_empty() {
        put(person_line("ORGANIZER", &ev.organizer, false));
    }
    for a in &ev.attendees {
        put(person_line("ATTENDEE", a, true));
    }
    if !ev.rrule.is_empty() {
        put(format!("RRULE:{}", ev.rrule));
    }
    if !ev.exdates.is_empty() {
        let list: Vec<String> = ev
            .exdates
            .iter()
            .map(|t| {
                if ev.all_day {
                    date_stamp(*t)
                } else {
                    stamp(*t)
                }
            })
            .collect();
        if ev.all_day {
            put(format!("EXDATE;VALUE=DATE:{}", list.join(",")));
        } else {
            put(format!("EXDATE:{}", list.join(",")));
        }
    }
    put(format!("SEQUENCE:{}", ev.sequence));
    if ev.cancelled {
        put("STATUS:CANCELLED".into());
    }
    // Die eigene Erinnerung geht niemanden sonst etwas an: nicht in Einladungen und Antworten.
    if let (Some(minutes), None) = (ev.reminder, method) {
        put("BEGIN:VALARM".into());
        put("ACTION:DISPLAY".into());
        put(format!("DESCRIPTION:{}", escape(&ev.title)));
        put(format!("TRIGGER:{}", trigger(minutes)));
        put("END:VALARM".into());
    }
    put("END:VEVENT".into());
}

// ---------- Wiederholungen ----------

#[derive(Debug, Default)]
struct Rule {
    freq: String,
    interval: i64,
    count: Option<u32>,
    until: Option<NaiveDateTime>,
    by_day: Vec<(Option<i32>, Weekday)>,
}

fn weekday(code: &str) -> Option<Weekday> {
    Some(match code {
        "MO" => Weekday::Mon,
        "TU" => Weekday::Tue,
        "WE" => Weekday::Wed,
        "TH" => Weekday::Thu,
        "FR" => Weekday::Fri,
        "SA" => Weekday::Sat,
        "SU" => Weekday::Sun,
        _ => return None,
    })
}

fn parse_rule(rrule: &str, all_day: bool) -> Option<Rule> {
    let mut rule = Rule {
        interval: 1,
        ..Rule::default()
    };
    for part in rrule.split(';') {
        let (key, value) = part.split_once('=')?;
        match key.trim() {
            "FREQ" => rule.freq = value.trim().to_string(),
            "INTERVAL" => rule.interval = value.trim().parse::<i64>().ok()?.max(1),
            "COUNT" => rule.count = value.trim().parse().ok(),
            "UNTIL" => {
                rule.until = parse_time(value).map(|(ts, date)| {
                    if date || all_day {
                        // Der ganze letzte Tag zählt noch dazu.
                        utc_naive(ts)
                            .date()
                            .and_hms_opt(23, 59, 59)
                            .unwrap_or_default()
                    } else {
                        local_naive(ts)
                    }
                })
            }
            "BYDAY" => {
                for code in value.split(',') {
                    let code = code.trim();
                    if code.len() < 2 {
                        continue;
                    }
                    let (n, day) = code.split_at(code.len() - 2);
                    if let Some(day) = weekday(day) {
                        rule.by_day.push((n.parse().ok(), day));
                    }
                }
            }
            _ => {}
        }
    }
    matches!(
        rule.freq.as_str(),
        "DAILY" | "WEEKLY" | "MONTHLY" | "YEARLY"
    )
    .then_some(rule)
}

/// Der n-te Wochentag eines Monats (n = -1: der letzte).
fn nth_weekday(year: i32, month: u32, n: i32, day: Weekday) -> Option<NaiveDate> {
    if n > 0 {
        NaiveDate::from_weekday_of_month_opt(year, month, day, n as u8)
    } else {
        let (ny, nm) = if month == 12 {
            (year + 1, 1)
        } else {
            (year, month + 1)
        };
        let mut d = NaiveDate::from_ymd_opt(ny, nm, 1)?.pred_opt()?;
        let mut left = -n;
        loop {
            if d.weekday() == day {
                left -= 1;
                if left == 0 {
                    return Some(d);
                }
            }
            d = d.pred_opt()?;
            if d.month() != month {
                return None;
            }
        }
    }
}

/// Beginn und Ende eines Termins als Ortszeit (ganztägig: Datum um Mitternacht).
pub(crate) fn local_span(ev: &Ev) -> (NaiveDateTime, NaiveDateTime) {
    if ev.all_day {
        (utc_naive(ev.start), utc_naive(ev.end))
    } else {
        (local_naive(ev.start), local_naive(ev.end))
    }
}

/// Alle Vorkommen des Termins, die den Zeitraum `from` (einschließlich) bis `to` (ausschließlich)
/// berühren, als Ortszeit.
pub(crate) fn occurrences(
    ev: &Ev,
    from: NaiveDate,
    to: NaiveDate,
) -> Vec<(NaiveDateTime, NaiveDateTime)> {
    let (start, end) = local_span(ev);
    let length = end - start;
    let (from, to) = (midnight(from), midnight(to));
    let touches =
        |s: NaiveDateTime| (s + length > from || (length.is_zero() && s >= from)) && s < to;
    let Some(rule) = (!ev.rrule.is_empty())
        .then(|| parse_rule(&ev.rrule, ev.all_day))
        .flatten()
    else {
        return if touches(start) {
            vec![(start, end)]
        } else {
            vec![]
        };
    };
    let skipped: Vec<NaiveDateTime> = ev
        .exdates
        .iter()
        .map(|t| {
            if ev.all_day {
                utc_naive(*t)
            } else {
                local_naive(*t)
            }
        })
        .collect();
    let mut out = vec![];
    let mut made = 0u32;
    let mut emit = |s: NaiveDateTime, out: &mut Vec<(NaiveDateTime, NaiveDateTime)>| -> bool {
        // false = Schluss
        if s < start {
            return true;
        }
        if rule.until.is_some_and(|u| s > u) || rule.count.is_some_and(|c| made >= c) || s >= to {
            return false;
        }
        made += 1;
        if touches(s) && !skipped.contains(&s) {
            out.push((s, s + length));
        }
        true
    };
    let time = start.time();
    'outer: for step in 0..20_000i64 {
        let n = step * rule.interval;
        match rule.freq.as_str() {
            "DAILY" => {
                if !emit(start + Duration::days(n), &mut out) {
                    break;
                }
            }
            "WEEKLY" => {
                let monday = start.date()
                    - Duration::days(start.weekday().num_days_from_monday() as i64)
                    + Duration::weeks(n);
                let mut days: Vec<u32> = rule
                    .by_day
                    .iter()
                    .map(|(_, d)| d.num_days_from_monday())
                    .collect();
                if days.is_empty() {
                    days.push(start.weekday().num_days_from_monday());
                }
                days.sort_unstable();
                days.dedup();
                for d in days {
                    if !emit((monday + Duration::days(d as i64)).and_time(time), &mut out) {
                        break 'outer;
                    }
                }
            }
            "MONTHLY" => {
                let months = start.year() as i64 * 12 + start.month0() as i64 + n;
                let (y, m) = ((months / 12) as i32, (months % 12) as u32 + 1);
                let date = match rule.by_day.first() {
                    Some((Some(nth), day)) => nth_weekday(y, m, *nth, *day),
                    _ => NaiveDate::from_ymd_opt(y, m, start.day()),
                };
                if let Some(date) = date {
                    if !emit(date.and_time(time), &mut out) {
                        break;
                    }
                } else if midnight(NaiveDate::from_ymd_opt(y, m, 1).unwrap_or_default()) >= to {
                    break;
                }
            }
            _ => {
                let y = start.year() + n as i32;
                if let Some(date) = NaiveDate::from_ymd_opt(y, start.month(), start.day()) {
                    if !emit(date.and_time(time), &mut out) {
                        break;
                    }
                } else if y > to.year() {
                    break;
                }
            }
        }
    }
    out
}

// ---------- Wiederholung für die Oberfläche ----------

pub(crate) fn repeat_of(rrule: &str) -> RepeatRule {
    match rrule {
        "" => RepeatRule::None,
        "FREQ=DAILY" => RepeatRule::Daily,
        "FREQ=WEEKLY" => RepeatRule::Weekly,
        "FREQ=WEEKLY;INTERVAL=2" => RepeatRule::EveryTwoWeeks,
        "FREQ=MONTHLY" => RepeatRule::Monthly,
        "FREQ=YEARLY" => RepeatRule::Yearly,
        _ => RepeatRule::Custom,
    }
}

fn rrule_of(repeat: RepeatRule, previous: &str) -> String {
    match repeat {
        RepeatRule::None => String::new(),
        RepeatRule::Daily => "FREQ=DAILY".into(),
        RepeatRule::Weekly => "FREQ=WEEKLY".into(),
        RepeatRule::EveryTwoWeeks => "FREQ=WEEKLY;INTERVAL=2".into(),
        RepeatRule::Monthly => "FREQ=MONTHLY".into(),
        RepeatRule::Yearly => "FREQ=YEARLY".into(),
        // Eine Regel, die Mail42 nicht selbst anbietet, bleibt beim Bearbeiten unverändert.
        RepeatRule::Custom => previous.to_string(),
    }
}

fn repeat_label(rrule: &str) -> String {
    match repeat_of(rrule) {
        RepeatRule::None => String::new(),
        RepeatRule::Daily => "Jeden Tag".into(),
        RepeatRule::Weekly => "Jede Woche".into(),
        RepeatRule::EveryTwoWeeks => "Alle zwei Wochen".into(),
        RepeatRule::Monthly => "Jeden Monat".into(),
        RepeatRule::Yearly => "Jedes Jahr".into(),
        RepeatRule::Custom => "Wiederholt sich".into(),
    }
}

// ---------- Beschriftungen ----------

fn clock(t: NaiveDateTime) -> String {
    format!("{:02}:{:02}", t.hour(), t.minute())
}

fn day_label(d: NaiveDate) -> String {
    format!(
        "{}, {}. {} {}",
        WEEKDAYS[d.weekday().num_days_from_monday() as usize],
        d.day(),
        MONTHS[d.month0() as usize],
        d.year()
    )
}

/// Der letzte Tag, an dem der Termin noch zu sehen ist.
fn last_day(start: NaiveDateTime, end: NaiveDateTime) -> NaiveDate {
    if end > start && end.time() == NaiveTime::MIN {
        end.date().pred_opt().unwrap_or(end.date())
    } else {
        end.date()
    }
}

/// „Mittwoch, 2. Dezember 2026, 10:00–11:30“, auch für ganztägige und mehrtägige Termine.
pub(crate) fn when_label(start: NaiveDateTime, end: NaiveDateTime, all_day: bool) -> String {
    let last = last_day(start, end);
    match (all_day, last == start.date()) {
        (true, true) => format!("{}, ganztägig", day_label(start.date())),
        (true, false) => format!("{} bis {}", day_label(start.date()), day_label(last)),
        (false, true) => format!(
            "{}, {}–{}",
            day_label(start.date()),
            clock(start),
            clock(end)
        ),
        (false, false) => format!(
            "{}, {} bis {}, {}",
            day_label(start.date()),
            clock(start),
            day_label(end.date()),
            clock(end)
        ),
    }
}

fn event_view(st: &Stored, start: NaiveDateTime, end: NaiveDateTime) -> CalendarEvent {
    let ev = &st.ev;
    let (start_ts, end_ts) = (local_ts(start), local_ts(end));
    CalendarEvent {
        id: st.id,
        calendar_id: st.calendar_id,
        title: if ev.title.is_empty() {
            "(Ohne Titel)".into()
        } else {
            ev.title.clone()
        },
        start: start_ts,
        end: end_ts,
        all_day: ev.all_day,
        start_label: if ev.all_day {
            String::new()
        } else {
            clock(start)
        },
        time_label: if ev.all_day {
            "Ganztägig".into()
        } else {
            format!("{}–{}", clock(start), clock(end))
        },
        when_label: when_label(start, end, ev.all_day),
        location: ev.location.clone(),
        notes: ev.notes.clone(),
        color: st.color.clone(),
        calendar_name: st.calendar_name.clone(),
        repeat_label: repeat_label(&ev.rrule),
        organizer: ev.organizer.display(),
        attendees: ev.attendees.iter().map(|a| a.display()).collect(),
        my_status: st.my_status.clone(),
        series: !ev.rrule.is_empty() || !st.override_of.is_empty(),
    }
}

// ---------- Speicher ----------

fn people_json(list: &[Person]) -> String {
    let rows: Vec<(&str, &str, &str)> = list
        .iter()
        .map(|p| (p.name.as_str(), p.email.as_str(), p.status.as_str()))
        .collect();
    serde_json::to_string(&rows).unwrap_or_else(|_| "[]".into())
}

fn people_from(json: &str) -> Vec<Person> {
    serde_json::from_str::<Vec<(String, String, String)>>(json)
        .unwrap_or_default()
        .into_iter()
        .map(|(name, email, status)| Person {
            name,
            email,
            status,
        })
        .collect()
}

const EVENT_COLUMNS: &str = "e.id, e.calendar_id, e.uid, e.title, e.start_ts, e.end_ts, e.all_day, e.location, e.notes,
     e.organizer_name, e.organizer_email, e.attendees, e.rrule, e.exdates, e.sequence, e.my_status, e.href, e.etag,
     c.name, c.color, e.raw, e.override_of, e.reminder";

fn stored(r: &rusqlite::Row<'_>) -> rusqlite::Result<Stored> {
    let exdates: String = r.get(13)?;
    Ok(Stored {
        id: r.get(0)?,
        calendar_id: r.get(1)?,
        ev: Ev {
            uid: r.get(2)?,
            title: r.get(3)?,
            start: r.get(4)?,
            end: r.get(5)?,
            all_day: r.get(6)?,
            location: r.get(7)?,
            notes: r.get(8)?,
            organizer: Person {
                name: r.get(9)?,
                email: r.get(10)?,
                status: String::new(),
            },
            attendees: people_from(&r.get::<_, String>(11)?),
            rrule: r.get(12)?,
            exdates: exdates.split(',').filter_map(|t| t.parse().ok()).collect(),
            sequence: r.get(14)?,
            cancelled: false,
            recurrence_id: None,
            reminder: Some(r.get::<_, i64>(22)?).filter(|m| *m >= 0),
        },
        raw: r.get(20)?,
        override_of: r.get(21)?,
        my_status: r.get(15)?,
        href: r.get(16)?,
        etag: r.get(17)?,
        calendar_name: r.get(18)?,
        color: r.get(19)?,
    })
}

/// Der eigene Kalender auf diesem Gerät. Wird beim ersten Gebrauch angelegt.
pub(crate) fn local_calendar(store: &Store) -> Result<i64> {
    let found: Option<i64> = store
        .conn
        .query_row(
            "SELECT id FROM calendars WHERE source_id=0 ORDER BY id LIMIT 1",
            [],
            |r| r.get(0),
        )
        .optional()?;
    match found {
        Some(id) => Ok(id),
        None => add_calendar(store, 0, "Mail42", COLORS[0], ""),
    }
}

pub(crate) fn add_calendar(
    store: &Store,
    source_id: i64,
    name: &str,
    color: &str,
    url: &str,
) -> Result<i64> {
    store.conn.execute(
        "INSERT INTO calendars (source_id, name, color, url) VALUES (?1, ?2, ?3, ?4)",
        params![source_id, name, color, url],
    )?;
    Ok(store.conn.last_insert_rowid())
}

/// Der Kalender, in dem neue Termine landen: der zuletzt gewählte, sonst der eigene.
pub(crate) fn default_calendar(store: &Store) -> Result<i64> {
    if let Some(id) = store
        .setting("calendar_default")
        .and_then(|v| v.parse::<i64>().ok())
    {
        let exists: Option<i64> = store
            .conn
            .query_row("SELECT id FROM calendars WHERE id=?1", [id], |r| r.get(0))
            .optional()?;
        if let Some(id) = exists {
            return Ok(id);
        }
    }
    local_calendar(store)
}

pub(crate) fn calendars(store: &Store) -> Result<Vec<CalendarInfo>> {
    local_calendar(store)?;
    let default = default_calendar(store)?;
    let mut st = store.conn.prepare(
        "SELECT c.id, c.name, c.color, c.visible, c.source_id, COALESCE(s.name, '')
         FROM calendars c LEFT JOIN dav_sources s ON s.id=c.source_id ORDER BY c.source_id, c.id",
    )?;
    let rows = st.query_map([], |r| {
        let id: i64 = r.get(0)?;
        let source: i64 = r.get(4)?;
        Ok(CalendarInfo {
            id,
            name: r.get(1)?,
            color: r.get(2)?,
            visible: r.get(3)?,
            remote: source != 0,
            source: if source == 0 {
                "Auf diesem Gerät".into()
            } else {
                r.get(5)?
            },
            is_default: id == default,
            source_id: source,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

/// Kalender, in die man eintragen kann (Kai, 12.12.2026: die Terminfrage fragt, wohin): sichtbar und kein
/// Link-Abo (die sind nur zum Lesen). Der Standardkalender steht vorn.
pub(crate) fn writable_calendars(store: &Store) -> Result<Vec<CalendarInfo>> {
    let subscriptions: Vec<i64> = {
        let mut st = store.conn.prepare("SELECT id FROM dav_sources WHERE url LIKE 'ics:%'")?;
        let ids = st.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?;
        ids
    };
    let mut list: Vec<CalendarInfo> = calendars(store)?
        .into_iter()
        .filter(|c| c.visible && !subscriptions.contains(&c.source_id))
        .collect();
    list.sort_by_key(|c| !c.is_default);
    Ok(list)
}

pub(crate) fn set_visible(store: &Store, id: i64, visible: bool) -> Result<()> {
    store.conn.execute(
        "UPDATE calendars SET visible=?2 WHERE id=?1",
        params![id, visible],
    )?;
    Ok(())
}

pub(crate) fn get(store: &Store, id: i64) -> Result<Stored> {
    store
        .conn
        .query_row(
            &format!("SELECT {EVENT_COLUMNS} FROM events e JOIN calendars c ON c.id=e.calendar_id WHERE e.id=?1 AND e.deleted=0"),
            [id],
            stored,
        )
        .optional()?
        .ok_or_else(|| Mail42Error::NotFound("Diesen Termin gibt es nicht mehr.".into()))
}

pub(crate) fn find_uid(store: &Store, uid: &str) -> Result<Option<Stored>> {
    Ok(store
        .conn
        .query_row(
            &format!("SELECT {EVENT_COLUMNS} FROM events e JOIN calendars c ON c.id=e.calendar_id WHERE e.uid=?1 AND e.deleted=0 ORDER BY e.id LIMIT 1"),
            [uid],
            stored,
        )
        .optional()?)
}

/// Legt den Termin an oder überschreibt den mit derselben Kennung im selben Kalender.
/// `dirty`: Die Änderung muss noch zum Server.
pub(crate) fn put(
    store: &Store,
    calendar_id: i64,
    ev: &Ev,
    my_status: &str,
    href: &str,
    etag: &str,
    dirty: bool,
) -> Result<i64> {
    let exdates: Vec<String> = ev.exdates.iter().map(|t| t.to_string()).collect();
    store.conn.execute(
        "INSERT INTO events (calendar_id, uid, title, start_ts, end_ts, all_day, location, notes, organizer_name,
                             organizer_email, attendees, rrule, exdates, sequence, my_status, href, etag, dirty, deleted,
                             reminder)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, 0, ?19)
         ON CONFLICT(calendar_id, uid) DO UPDATE SET
            title=excluded.title, start_ts=excluded.start_ts, end_ts=excluded.end_ts, all_day=excluded.all_day,
            location=excluded.location, notes=excluded.notes, organizer_name=excluded.organizer_name,
            organizer_email=excluded.organizer_email, attendees=excluded.attendees, rrule=excluded.rrule,
            exdates=excluded.exdates, sequence=excluded.sequence,
            my_status=CASE WHEN excluded.my_status='' THEN events.my_status ELSE excluded.my_status END,
            href=CASE WHEN excluded.href='' THEN events.href ELSE excluded.href END,
            etag=excluded.etag, dirty=excluded.dirty, deleted=0, reminder=excluded.reminder",
        params![
            calendar_id,
            ev.uid,
            ev.title,
            ev.start,
            ev.end,
            ev.all_day,
            ev.location,
            ev.notes,
            ev.organizer.name,
            ev.organizer.email,
            people_json(&ev.attendees),
            ev.rrule,
            exdates.join(","),
            ev.sequence,
            my_status,
            href,
            etag,
            dirty,
            ev.reminder.unwrap_or(-1)
        ],
    )?;
    Ok(store.conn.query_row(
        "SELECT id FROM events WHERE calendar_id=?1 AND uid=?2",
        params![calendar_id, ev.uid],
        |r| r.get(0),
    )?)
}

pub(crate) fn is_remote(store: &Store, calendar_id: i64) -> bool {
    store
        .conn
        .query_row(
            "SELECT source_id FROM calendars WHERE id=?1",
            [calendar_id],
            |r| r.get::<_, i64>(0),
        )
        .map(|s| s != 0)
        .unwrap_or(false)
}

/// Löscht den Termin. Liegt er auch auf einem Server, verschwindet er dort beim nächsten Abgleich.
pub(crate) fn delete(store: &Store, id: i64) -> Result<()> {
    let st = get(store, id)?;
    if let Some(at) = override_at(&st) {
        // Ein einzeln geänderter Termin einer Serie: Er verschwindet, und die Serie lässt ihn aus.
        store.conn.execute("DELETE FROM events WHERE id=?1", [id])?;
        if let Some(mut master) = master_of(store, &st)? {
            skip_occurrence(store, &mut master, at)?;
        }
        return Ok(());
    }
    if is_remote(store, st.calendar_id) && !st.href.is_empty() {
        store
            .conn
            .execute("UPDATE events SET deleted=1, dirty=1 WHERE id=?1", [id])?;
        // Die Einzeltermine der Serie gehen mit; der Abgleich räumt sie mit der Serie weg.
        store.conn.execute(
            "UPDATE events SET deleted=1 WHERE calendar_id=?1 AND override_of=?2 AND override_of<>''",
            params![st.calendar_id, st.ev.uid],
        )?;
    } else {
        store.conn.execute("DELETE FROM events WHERE id=?1", [id])?;
        store.conn.execute(
            "DELETE FROM events WHERE calendar_id=?1 AND override_of=?2 AND override_of<>''",
            params![st.calendar_id, st.ev.uid],
        )?;
    }
    Ok(())
}

/// Die Serie lässt dieses eine Vorkommen aus.
fn skip_occurrence(store: &Store, master: &mut Stored, at: i64) -> Result<()> {
    if !master.ev.exdates.contains(&at) {
        master.ev.exdates.push(at);
    }
    master.ev.sequence += 1;
    let remote = is_remote(store, master.calendar_id);
    put(
        store,
        master.calendar_id,
        &master.ev,
        "",
        &master.href,
        &master.etag,
        remote,
    )?;
    Ok(())
}

/// Das Vorkommen der Serie, das zu diesem Zeitpunkt beginnt: sein Kennzeichen in der Serie, Beginn und Ende.
fn occurrence_at(
    store: &Store,
    master: &Stored,
    start: i64,
) -> Result<(i64, NaiveDateTime, NaiveDateTime)> {
    let day = local_naive(start).date();
    // Wo schon ein Einzeltermin steht, gibt es das ursprüngliche Vorkommen nicht mehr.
    let mut ev = master.ev.clone();
    for single in overrides_of(store, master)? {
        if let Some(at) = override_at(&single) {
            ev.exdates.push(at);
        }
    }
    occurrences(&ev, day - Duration::days(1), day + Duration::days(2))
        .into_iter()
        .find(|(begin, _)| {
            if ev.all_day {
                begin.date() == day
            } else {
                local_ts(*begin) == start
            }
        })
        .map(|(begin, finish)| {
            let at = if ev.all_day {
                midnight(begin.date()).and_utc().timestamp()
            } else {
                local_ts(begin)
            };
            (at, begin, finish)
        })
        .ok_or_else(|| {
            Mail42Error::NotFound("Diesen einzelnen Termin der Serie gibt es nicht mehr.".into())
        })
}

/// Löscht nur diesen einen Termin einer Serie. Bei einem einmaligen Termin ist es dasselbe wie Löschen.
pub(crate) fn delete_occurrence(store: &Store, id: i64, start: i64) -> Result<()> {
    let mut st = get(store, id)?;
    if !st.override_of.is_empty() || st.ev.rrule.is_empty() {
        return delete(store, id);
    }
    let (at, _, _) = occurrence_at(store, &st, start)?;
    skip_occurrence(store, &mut st, at)
}

/// Die einzelnen Tage eines Termins zum Auswählen beim Löschen (Kai, 11.12.2026: nicht einfach alle löschen,
/// es kann ja nur ein Tag ausfallen). Bei einer Serie jedes Vorkommen samt einzeln geänderter Termine, bei einem
/// ganztägigen Termin über mehrere Tage jeder Tag. Sonst nur der Termin selbst. Lange Serien: höchstens 60
/// Termine, ab gestern.
pub(crate) fn series_days(store: &Store, id: i64, today: NaiveDate) -> Result<Vec<CalendarEvent>> {
    let st = get(store, id)?;
    let master = if st.override_of.is_empty() {
        st.clone()
    } else {
        match master_of(store, &st)? {
            Some(m) => m,
            None => return Ok(vec![view_of(&st)]),
        }
    };
    if master.ev.rrule.is_empty() {
        let (start, end) = local_span(&master.ev);
        if !master.ev.all_day || (end.date() - start.date()).num_days() <= 1 {
            return Ok(vec![view_of(&master)]);
        }
        return Ok((0..(end.date() - start.date()).num_days())
            .map(|i| {
                let d = start.date() + Duration::days(i);
                event_view(&master, midnight(d), midnight(d + Duration::days(1)))
            })
            .collect());
    }
    let singles = overrides_of(store, &master)?;
    let mut ev = master.ev.clone();
    ev.exdates.extend(singles.iter().filter_map(override_at));
    let (first, _) = local_span(&master.ev);
    let mut all: Vec<CalendarEvent> = occurrences(&ev, first.date(), first.date() + Duration::days(3 * 366))
        .into_iter()
        .map(|(b, e)| event_view(&master, b, e))
        .chain(singles.iter().map(view_of))
        .collect();
    all.sort_by_key(|e| e.start);
    if all.len() > 60 {
        let from = local_ts(midnight(today - Duration::days(1)));
        all.retain(|e| e.end > from);
        all.truncate(60);
    }
    Ok(all)
}

/// Die Serie hinter einem Termin (bei einem einzeln geänderten Termin ihre Nummer), sonst er selbst.
pub(crate) fn root_id(store: &Store, id: i64) -> Result<i64> {
    let st = get(store, id)?;
    if st.override_of.is_empty() {
        return Ok(id);
    }
    Ok(master_of(store, &st)?.map_or(id, |m| m.id))
}

fn view_of(st: &Stored) -> CalendarEvent {
    let (b, e) = local_span(&st.ev);
    event_view(st, b, e)
}

/// Ganztägiger Termin über mehrere Tage: nur die genannten Tage (Beginn wie in [`series_days`]) fallen weg.
/// Was übrig bleibt, wird zu einem oder mehreren zusammenhängenden Terminen. Gibt die Entwürfe zum
/// Speichern zurück (der erste ersetzt den Termin, die weiteren sind neu); leer = alles weg.
pub(crate) fn drop_days(store: &Store, id: i64, starts: &[i64], own: &std::collections::HashSet<String>) -> Result<Vec<EventDraft>> {
    let st = get(store, id)?;
    let (start, end) = local_span(&st.ev);
    let gone: Vec<NaiveDate> = starts.iter().map(|t| local_naive(*t).date()).collect();
    let mut runs: Vec<(NaiveDate, NaiveDate)> = vec![];
    for i in 0..(end.date() - start.date()).num_days() {
        let d = start.date() + Duration::days(i);
        if gone.contains(&d) {
            continue;
        }
        match runs.last_mut() {
            Some((_, last)) if *last + Duration::days(1) == d => *last = d,
            _ => runs.push((d, d)),
        }
    }
    let base = single_draft(store, &st, own)?;
    Ok(runs
        .into_iter()
        .enumerate()
        .map(|(i, (a, b))| {
            let mut d = base.clone();
            if i > 0 {
                d.id = 0;
            }
            d.start = local_ts(midnight(a) + Duration::hours(12));
            d.end = local_ts(midnight(b) + Duration::hours(12));
            d
        })
        .collect())
}

/// Verschiebt den Entwurf auf einen neuen Beginn; die Dauer bleibt. Ganztägige Termine wandern um ganze Tage.
pub(crate) fn shift_draft(draft: &mut EventDraft, new_start: i64) {
    if draft.all_day {
        let days = (local_naive(new_start).date() - local_naive(draft.start).date()).num_days();
        let step = Duration::days(days);
        draft.start = local_ts(local_naive(draft.start) + step);
        draft.end = local_ts(local_naive(draft.end) + step);
    } else {
        let shift = new_start - draft.start;
        draft.start += shift;
        draft.end += shift;
    }
}

/// Der Termin, wie er in einer Mail an die Teilnehmer steht: Ein einzeln geänderter Termin einer Serie
/// trägt die Kennung der Serie und den Zeitpunkt, den er ersetzt.
pub(crate) fn mail_shape(st: &Stored) -> Ev {
    as_override(st).map_or_else(|| st.ev.clone(), |(_, ev)| ev)
}

/// Ein Vorkommen der Serie als eigener Termin für eine Mail: so, wie es ohne Änderung stattfindet.
/// `at` ist der Zeitpunkt des Vorkommens, wie ihn [`occurrence_draft`] liefert.
pub(crate) fn occurrence_ev(store: &Store, series_id: i64, at: i64) -> Result<Ev> {
    let master = get(store, series_id)?;
    let mut ev = master.ev.clone();
    ev.recurrence_id = Some(at);
    ev.rrule.clear();
    ev.exdates.clear();
    let start = if ev.all_day {
        // Ganztägige Vorkommen sind als Mitternacht ohne Zeitzone abgelegt.
        chrono::DateTime::from_timestamp(at, 0)
            .map(|d| local_ts(midnight(d.date_naive())))
            .unwrap_or(at)
    } else {
        at
    };
    if let Ok((_, begin, finish)) = occurrence_at(store, &master, start) {
        if ev.all_day {
            ev.start = midnight(begin.date()).and_utc().timestamp();
            ev.end = midnight(finish.date()).and_utc().timestamp();
            if ev.end <= ev.start {
                ev.end = ev.start + 86_400;
            }
        } else {
            ev.start = local_ts(begin);
            ev.end = local_ts(finish);
        }
    } else {
        // Das Vorkommen gibt es so nicht mehr: Länge der Serie ab dem genannten Zeitpunkt.
        let length = master.ev.end - master.ev.start;
        ev.start = at;
        ev.end = at + length;
    }
    Ok(ev)
}

/// Ein einzelner Termin einer Serie zum Bearbeiten. Gespeichert wird er als eigener Termin, der dieses
/// eine Vorkommen ersetzt; die Serie selbst bleibt, wie sie ist.
pub(crate) fn occurrence_draft(
    store: &Store,
    id: i64,
    start: i64,
    own: &std::collections::HashSet<String>,
) -> Result<EventDraft> {
    let st = get(store, id)?;
    if !st.override_of.is_empty() || st.ev.rrule.is_empty() {
        return single_draft(store, &st, own);
    }
    let (at, begin, finish) = occurrence_at(store, &st, start)?;
    let mut draft = draft_of(&st, own);
    draft.id = 0;
    draft.series_id = st.id;
    draft.occurrence = at;
    draft.start = local_ts(begin);
    draft.end = if st.ev.all_day {
        local_ts(midnight(last_day(begin, finish)))
    } else {
        local_ts(finish)
    };
    draft.repeat = RepeatRule::None;
    draft.can_invite = false;
    Ok(draft)
}

/// Der Entwurf eines gespeicherten Termins; bei einem Einzeltermin einer Serie mit dem Verweis auf sie.
pub(crate) fn single_draft(
    store: &Store,
    st: &Stored,
    own: &std::collections::HashSet<String>,
) -> Result<EventDraft> {
    let mut draft = draft_of(st, own);
    if let Some(at) = override_at(st) {
        draft.series_id = master_of(store, st)?.map_or(-1, |m| m.id);
        draft.occurrence = at;
        draft.can_invite = false;
    }
    Ok(draft)
}

/// Trennt bei einer Ausnahme die Kennung der Serie vom ursprünglichen Zeitpunkt.
const OVERRIDE_MARK: &str = "#ausnahme-";

/// Legt einen Termin ab, wie er vom Server kam (`raw`). Ausnahmen einer Serie bekommen eine eigene Zeile.
pub(crate) fn put_from_server(
    store: &Store,
    calendar_id: i64,
    ev: &Ev,
    href: &str,
    etag: &str,
    raw: &str,
) -> Result<i64> {
    let (stored_ev, override_of) = match ev.recurrence_id {
        Some(at) => {
            let mut single = ev.clone();
            single.uid = format!("{}{OVERRIDE_MARK}{at}", ev.uid);
            single.rrule.clear();
            (single, ev.uid.clone())
        }
        None => (ev.clone(), String::new()),
    };
    let id = put(store, calendar_id, &stored_ev, "", href, etag, false)?;
    store.conn.execute(
        "UPDATE events SET raw=?2, override_of=?3 WHERE id=?1",
        params![id, raw, override_of],
    )?;
    Ok(id)
}

/// Vorkommen, die durch eine Ausnahme ersetzt sind: je Serie die ursprünglichen Zeitpunkte.
fn replaced(store: &Store) -> Result<std::collections::HashMap<(i64, String), Vec<i64>>> {
    let mut st = store.conn.prepare(
        "SELECT calendar_id, override_of, uid FROM events WHERE override_of<>'' AND deleted=0",
    )?;
    let rows = st.query_map([], |r| {
        Ok((
            r.get::<_, i64>(0)?,
            r.get::<_, String>(1)?,
            r.get::<_, String>(2)?,
        ))
    })?;
    let mut map: std::collections::HashMap<(i64, String), Vec<i64>> = Default::default();
    for row in rows {
        let (calendar, master, uid) = row?;
        if let Some(at) = uid
            .rsplit_once(OVERRIDE_MARK)
            .and_then(|(_, t)| t.parse().ok())
        {
            map.entry((calendar, master)).or_default().push(at);
        }
    }
    Ok(map)
}

/// Felder eines Termins, die Mail42 selbst schreibt. Alles andere bleibt beim Ändern erhalten.
const OWN_EVENT: [&str; 12] = [
    "UID",
    "DTSTAMP",
    "DTSTART",
    "DTEND",
    "DURATION",
    "SUMMARY",
    "LOCATION",
    "DESCRIPTION",
    "RRULE",
    "EXDATE",
    "SEQUENCE",
    "STATUS",
];

fn line_name(line: &str) -> String {
    line.split([':', ';'])
        .next()
        .unwrap_or("")
        .to_ascii_uppercase()
}

/// Der Termin für den Server. Kam er von dort (`raw`), wird nur der geänderte Teil ersetzt:
/// Erinnerungen, Teilnehmer mit ihren Angaben und Ausnahmen der Serie bleiben stehen.
pub(crate) fn ics_for_server(st: &Stored, overrides: &[Stored], mine: bool, now: i64) -> String {
    // Die einzeln geänderten Termine der Serie, mit dem Zeitpunkt, den sie ersetzen.
    let singles: Vec<(i64, Ev)> = overrides.iter().filter_map(as_override).collect();
    let fresh = || {
        let mut all: Vec<&Ev> = vec![&st.ev];
        all.extend(singles.iter().map(|(_, e)| e));
        write_calendar(&all, None, now)
    };
    if st.raw.is_empty() {
        return fresh();
    }
    let lines: Vec<&str> = st
        .raw
        .split('\n')
        .map(|l| l.strip_suffix('\r').unwrap_or(l))
        .collect();
    let mut out = String::new();
    let mut done = false;
    let mut used: Vec<i64> = vec![];
    let mut i = 0;
    while i < lines.len() {
        let line = lines[i];
        if !line.eq_ignore_ascii_case("BEGIN:VEVENT") {
            if line.eq_ignore_ascii_case("END:VCALENDAR") {
                // Neu angelegte Einzeltermine kommen ans Ende.
                for (at, ev) in &singles {
                    if !used.contains(at) {
                        write_event(ev, None, now, &mut out);
                    }
                }
                used.extend(singles.iter().map(|(at, _)| *at));
            }
            if !line.is_empty() {
                out.push_str(line);
                out.push_str("\r\n");
            }
            i += 1;
            continue;
        }
        let end = (i..lines.len())
            .find(|j| lines[*j].eq_ignore_ascii_case("END:VEVENT"))
            .unwrap_or(lines.len() - 1);
        let block = &lines[i + 1..end];
        let replaces = block
            .iter()
            .find(|l| line_name(l) == "RECURRENCE-ID")
            .and_then(|l| crate::calendar::lines(l).into_iter().next())
            .and_then(|l| parse_time(&l.value))
            .map(|(at, _)| at);
        match replaces {
            Some(at) => {
                // Gibt es den Einzeltermin hier noch, bekommt er unsere Werte; sonst wurde er gelöscht.
                if let Some((_, ev)) = singles.iter().find(|(t, _)| *t == at) {
                    merge_block(&mut out, block, ev, mine, now);
                    used.push(at);
                }
            }
            None if !done => {
                done = true;
                merge_block(&mut out, block, &st.ev, mine, now);
            }
            None => {
                for l in &lines[i..=end] {
                    out.push_str(l);
                    out.push_str("\r\n");
                }
            }
        }
        i = end + 1;
    }
    if done {
        out
    } else {
        fresh()
    }
}

/// Ein gespeicherter Einzeltermin einer Serie, wie er in der Datei der Serie steht: mit der Kennung
/// der Serie und dem Zeitpunkt des Vorkommens, das er ersetzt.
pub(crate) fn as_override(row: &Stored) -> Option<(i64, Ev)> {
    let at = override_at(row)?;
    let mut ev = row.ev.clone();
    ev.uid = row.override_of.clone();
    ev.recurrence_id = Some(at);
    ev.rrule.clear();
    ev.exdates.clear();
    Some((at, ev))
}

/// Welches Vorkommen der Serie dieser Einzeltermin ersetzt.
pub(crate) fn override_at(row: &Stored) -> Option<i64> {
    if row.override_of.is_empty() {
        return None;
    }
    row.ev
        .uid
        .rsplit_once(OVERRIDE_MARK)
        .and_then(|(_, t)| t.parse().ok())
}

/// Schreibt einen Terminblock für den Server: unsere Werte, dazu alles aus dem Block des Servers, was
/// Mail42 nicht kennt. Teilnehmer bleiben wörtlich stehen, solange jemand anderes einlädt (`mine` = false).
fn merge_block(out: &mut String, block: &[&str], ev: &Ev, mine: bool, now: i64) {
    let old = parse_ics(&format!(
        "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\n{}\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n",
        block.join("\r\n")
    ))
    .events
    .into_iter()
    .next();
    // Wurde die Erinnerung nicht angefasst, bleiben die Erinnerungen des Servers wörtlich stehen (auch
    // mehrere oder solche per Mail). Sonst ersetzt die eigene sie alle.
    let own_alarm = old.as_ref().is_none_or(|o| o.reminder != ev.reminder);
    let people = |name: &str| matches!(name, "ORGANIZER" | "ATTENDEE");
    let mut fresh = String::new();
    write_event(ev, None, now, &mut fresh);
    out.push_str("BEGIN:VEVENT\r\n");
    let mut alarm: Vec<&str> = vec![];
    let mut keep = false;
    let mut nested = false;
    for line in fresh.split("\r\n") {
        if line.is_empty() || line == "BEGIN:VEVENT" || line == "END:VEVENT" {
            continue;
        }
        if line == "BEGIN:VALARM" {
            nested = true;
        }
        if nested {
            alarm.push(line);
            if line == "END:VALARM" {
                nested = false;
            }
            continue;
        }
        if !line.starts_with(' ') {
            let name = line_name(line);
            // Welches Vorkommen ersetzt wird, steht schon im Block des Servers, in dessen Schreibweise.
            keep = name != "RECURRENCE-ID" && (mine || !people(&name));
        }
        if keep {
            out.push_str(line);
            out.push_str("\r\n");
        }
    }
    let mut depth = 0;
    let mut keep = false;
    let mut dropping = false;
    for l in block {
        if l.starts_with(' ') || l.starts_with('\t') {
            if keep {
                out.push_str(l);
                out.push_str("\r\n");
            }
            continue;
        }
        let name = line_name(l);
        if name == "BEGIN" {
            depth += 1;
            if depth == 1 && own_alarm && l.trim().eq_ignore_ascii_case("BEGIN:VALARM") {
                dropping = true;
            }
        }
        keep = !l.is_empty()
            && !dropping
            && (depth > 0 || !(OWN_EVENT.contains(&name.as_str()) || (mine && people(&name))));
        if keep {
            out.push_str(l);
            out.push_str("\r\n");
        }
        if name == "END" {
            depth -= 1;
            if depth == 0 {
                dropping = false;
            }
        }
    }
    if own_alarm {
        for l in &alarm {
            out.push_str(l);
            out.push_str("\r\n");
        }
    }
    out.push_str("END:VEVENT\r\n");
}

/// Die einzeln geänderten Termine einer Serie.
pub(crate) fn overrides_of(store: &Store, master: &Stored) -> Result<Vec<Stored>> {
    let mut st = store.conn.prepare(&format!(
        "SELECT {EVENT_COLUMNS} FROM events e JOIN calendars c ON c.id=e.calendar_id
         WHERE e.calendar_id=?1 AND e.override_of=?2 AND e.deleted=0 ORDER BY e.start_ts"
    ))?;
    let rows = st.query_map(params![master.calendar_id, master.ev.uid], stored)?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

/// Die Serie, zu der ein Einzeltermin gehört.
fn master_of(store: &Store, single: &Stored) -> Result<Option<Stored>> {
    Ok(store
        .conn
        .query_row(
            &format!(
                "SELECT {EVENT_COLUMNS} FROM events e JOIN calendars c ON c.id=e.calendar_id
                 WHERE e.calendar_id=?1 AND e.uid=?2 AND e.override_of='' AND e.deleted=0"
            ),
            params![single.calendar_id, single.override_of],
            stored,
        )
        .optional()?)
}

/// Die Serie muss neu zum Server: Einer ihrer Einzeltermine hat sich geändert.
fn touch_master(store: &Store, master: &Stored) -> Result<()> {
    if is_remote(store, master.calendar_id) {
        store
            .conn
            .execute("UPDATE events SET dirty=1 WHERE id=?1", [master.id])?;
    }
    Ok(())
}

fn new_uid() -> String {
    let mut bytes = [0u8; 12];
    let _ = getrandom::getrandom(&mut bytes);
    let hex: String = bytes.iter().map(|b| format!("{b:02x}")).collect();
    format!("{hex}@mail42")
}

/// Alle sichtbaren Termine, die den Zeitraum berühren könnten.
fn candidates(store: &Store, from: NaiveDate, to: NaiveDate) -> Result<Vec<Stored>> {
    let low = midnight(from).and_utc().timestamp() - 2 * 86_400;
    let high = midnight(to).and_utc().timestamp() + 2 * 86_400;
    let mut st = store.conn.prepare(&format!(
        "SELECT {EVENT_COLUMNS} FROM events e JOIN calendars c ON c.id=e.calendar_id
         WHERE e.deleted=0 AND c.visible=1 AND e.start_ts < ?2 AND (e.rrule<>'' OR e.end_ts > ?1)"
    ))?;
    let rows = st.query_map(params![low, high], stored)?;
    let mut list: Vec<Stored> = rows.collect::<rusqlite::Result<_>>()?;
    // Wo eine Ausnahme ein Vorkommen ersetzt, fällt das ursprüngliche weg.
    let replaced = replaced(store)?;
    if !replaced.is_empty() {
        for st in &mut list {
            if let Some(times) = replaced.get(&(st.calendar_id, st.ev.uid.clone())) {
                st.ev.exdates.extend(times);
            }
        }
    }
    Ok(list)
}

/// Alle Termine im Zeitraum, nach Tag sortiert: ganztägige zuerst, dann nach Uhrzeit.
pub(crate) fn by_day(
    store: &Store,
    from: NaiveDate,
    to: NaiveDate,
) -> Result<std::collections::BTreeMap<NaiveDate, Vec<CalendarEvent>>> {
    let mut days: std::collections::BTreeMap<NaiveDate, Vec<CalendarEvent>> = Default::default();
    for st in candidates(store, from, to)? {
        for (start, end) in occurrences(&st.ev, from, to) {
            let view = event_view(&st, start, end);
            let mut day = start.date().max(from);
            let last = last_day(start, end);
            while day <= last && day < to {
                days.entry(day).or_default().push(view.clone());
                let Some(next) = day.succ_opt() else { break };
                day = next;
            }
        }
    }
    for list in days.values_mut() {
        list.sort_by(|a, b| {
            (!a.all_day, a.start, a.title.as_str()).cmp(&(!b.all_day, b.start, b.title.as_str()))
        });
    }
    Ok(days)
}

fn date_key(d: NaiveDate) -> String {
    d.format("%Y-%m-%d").to_string()
}

/// Die Monatsansicht: sechs Wochen ab dem Montag vor dem Ersten.
pub(crate) fn month(
    store: &Store,
    year: i32,
    month: u32,
    today: NaiveDate,
) -> Result<CalendarMonth> {
    let first = NaiveDate::from_ymd_opt(year, month.clamp(1, 12), 1)
        .ok_or_else(|| Mail42Error::InvalidInput("Diesen Monat gibt es nicht.".into()))?;
    let grid = first - Duration::days(first.weekday().num_days_from_monday() as i64);
    let end = grid + Duration::days(42);
    let mut events = by_day(store, grid, end)?;
    let days = (0..42)
        .map(|i| {
            let d = grid + Duration::days(i);
            CalendarDay {
                date_key: date_key(d),
                day: d.day(),
                in_month: d.month() == first.month(),
                today: d == today,
                weekend: d.weekday().num_days_from_monday() >= 5,
                start: local_ts(midnight(d)),
                label: day_label(d),
                events: events.remove(&d).unwrap_or_default(),
            }
        })
        .collect();
    let (prev_year, prev_month) = if first.month() == 1 {
        (year - 1, 12)
    } else {
        (year, first.month() - 1)
    };
    let (next_year, next_month) = if first.month() == 12 {
        (year + 1, 1)
    } else {
        (year, first.month() + 1)
    };
    Ok(CalendarMonth {
        title: format!("{} {}", MONTHS[first.month0() as usize], year),
        year,
        month: first.month(),
        prev_year,
        prev_month,
        next_year,
        next_month,
        weekdays: WEEKDAYS_SHORT.iter().map(|s| s.to_string()).collect(),
        weeks: (0..6)
            .map(|w| (grid + Duration::days(w * 7)).iso_week().week())
            .collect(),
        days,
    })
}

/// Die nächsten Tage mit Terminen, ab heute: „Heute“, „Morgen“, dann mit Datum.
pub(crate) fn agenda(store: &Store, days: u32, today: NaiveDate) -> Result<Vec<AgendaDay>> {
    let end = today + Duration::days(days.clamp(1, 366) as i64);
    Ok(by_day(store, today, end)?
        .into_iter()
        .map(|(d, events)| AgendaDay {
            title: match (d - today).num_days() {
                0 => "Heute".into(),
                1 => "Morgen".into(),
                _ => format!(
                    "{}, {}. {}",
                    WEEKDAYS[d.weekday().num_days_from_monday() as usize],
                    d.day(),
                    MONTHS[d.month0() as usize]
                ),
            },
            date_key: date_key(d),
            events,
        })
        .collect())
}

const MONTHS_SHORT: [&str; 12] = [
    "Jan.", "Feb.", "März", "Apr.", "Mai", "Juni", "Juli", "Aug.", "Sep.", "Okt.", "Nov.", "Dez.",
];

/// Legt die Termine eines Tages nebeneinander, wo sie sich überschneiden. Erwartet sie nach Beginn sortiert.
fn lay_out(timed: &mut [TimedEvent]) {
    let mut group_start = 0;
    let mut group_end = 0u32;
    // Wann die jeweilige Spalte wieder frei ist.
    let mut free_at: Vec<u32> = Vec::new();
    for i in 0..timed.len() {
        if i > group_start && timed[i].start_minute >= group_end {
            let lanes = free_at.len() as u32;
            for t in &mut timed[group_start..i] {
                t.lanes = lanes;
            }
            group_start = i;
            free_at.clear();
            group_end = 0;
        }
        let start = timed[i].start_minute;
        let lane = match free_at.iter().position(|end| *end <= start) {
            Some(lane) => lane,
            None => {
                free_at.push(0);
                free_at.len() - 1
            }
        };
        free_at[lane] = timed[i].end_minute;
        timed[i].lane = lane as u32;
        group_end = group_end.max(timed[i].end_minute);
    }
    let lanes = free_at.len() as u32;
    for t in &mut timed[group_start..] {
        t.lanes = lanes;
    }
}

/// Die Wochen- oder Tagesansicht. `days` = 1: genau dieser Tag. Sonst die Woche ab Montag, in der `start`
/// liegt, mit so vielen Tagen (5 = Arbeitswoche, 7 = ganze Woche).
pub(crate) fn week(
    store: &Store,
    start: NaiveDate,
    days: u32,
    now: NaiveDateTime,
) -> Result<CalendarWeek> {
    let days = days.clamp(1, 7) as i64;
    let (first, step) = if days == 1 {
        (start, 1)
    } else {
        (
            start - Duration::days(start.weekday().num_days_from_monday() as i64),
            7,
        )
    };
    let end = first + Duration::days(days);
    let today = now.date();
    let mut list: Vec<WeekDay> = (0..days)
        .map(|i| {
            let d = first + Duration::days(i);
            WeekDay {
                date_key: date_key(d),
                day: d.day(),
                weekday: WEEKDAYS_SHORT[d.weekday().num_days_from_monday() as usize].into(),
                label: day_label(d),
                today: d == today,
                weekend: d.weekday().num_days_from_monday() >= 5,
                start: local_ts(midnight(d)),
                all_day: Vec::new(),
                timed: Vec::new(),
            }
        })
        .collect();
    let (mut first_minute, mut last_minute) = (7 * 60, 19 * 60);
    for st in candidates(store, first, end)? {
        for (begin, finish) in occurrences(&st.ev, first, end) {
            let view = event_view(&st, begin, finish);
            for (i, day) in list.iter_mut().enumerate() {
                let d = first + Duration::days(i as i64);
                let (day_start, day_end) = (midnight(d), midnight(d) + Duration::days(1));
                if st.ev.all_day {
                    if d >= begin.date() && d <= last_day(begin, finish) {
                        day.all_day.push(view.clone());
                    }
                    continue;
                }
                // Ein Termin ohne Dauer zählt an seinem Tag, sonst muss er in den Tag hineinreichen.
                let touches = if finish > begin {
                    begin < day_end && finish > day_start
                } else {
                    begin >= day_start && begin < day_end
                };
                if !touches {
                    continue;
                }
                // Deckt ein Termin den ganzen Tag ab, gehört er in die Zeile oben, nicht als Balken über 24 Stunden.
                if begin <= day_start && finish >= day_end {
                    day.all_day.push(view.clone());
                    continue;
                }
                let from = (begin.max(day_start) - day_start)
                    .num_minutes()
                    .clamp(0, 1425) as u32;
                let to = (finish.min(day_end) - day_start)
                    .num_minutes()
                    .clamp(0, 1440) as u32;
                let to = to.max(from + 15).min(1440);
                // Nur echter Beginn und echtes Ende erweitern den Bereich, nicht der Schnitt um Mitternacht.
                if begin >= day_start {
                    first_minute = first_minute.min(from / 60 * 60);
                }
                if finish <= day_end {
                    last_minute = last_minute.max(to.div_ceil(60) * 60);
                }
                day.timed.push(TimedEvent {
                    event: view.clone(),
                    start_minute: from,
                    end_minute: to,
                    lane: 0,
                    lanes: 1,
                });
            }
        }
    }
    for day in &mut list {
        day.all_day
            .sort_by(|a, b| (a.start, a.title.as_str()).cmp(&(b.start, b.title.as_str())));
        day.timed.sort_by(|a, b| {
            (
                a.start_minute,
                std::cmp::Reverse(a.end_minute),
                a.event.title.as_str(),
            )
                .cmp(&(
                    b.start_minute,
                    std::cmp::Reverse(b.end_minute),
                    b.event.title.as_str(),
                ))
        });
        lay_out(&mut day.timed);
    }
    let last = end - Duration::days(1);
    let title = if days == 1 {
        day_label(first)
    } else if first.month() == last.month() {
        format!(
            "{}. – {}. {} {}",
            first.day(),
            last.day(),
            MONTHS[last.month0() as usize],
            last.year()
        )
    } else if first.year() == last.year() {
        format!(
            "{}. {} – {}. {} {}",
            first.day(),
            MONTHS_SHORT[first.month0() as usize],
            last.day(),
            MONTHS_SHORT[last.month0() as usize],
            last.year()
        )
    } else {
        format!(
            "{}. {} {} – {}. {} {}",
            first.day(),
            MONTHS_SHORT[first.month0() as usize],
            first.year(),
            last.day(),
            MONTHS_SHORT[last.month0() as usize],
            last.year()
        )
    };
    Ok(CalendarWeek {
        title,
        week: first.iso_week().week(),
        prev_start: local_ts(midnight(first - Duration::days(step))),
        next_start: local_ts(midnight(first + Duration::days(step))),
        days: list,
        first_minute,
        last_minute,
        now_minute: now.hour() * 60 + now.minute(),
    })
}

// ---------- Suche ----------

/// Sucht in Titel, Ort, Notizen und Teilnehmern aller sichtbaren Kalender. Alle Wörter müssen vorkommen,
/// Groß- und Kleinschreibung ist egal. Erst kommt, was noch bevorsteht (das Nächste zuerst), dann
/// Vergangenes (das Jüngste zuerst). Eine Serie steht einmal da: mit ihrem nächsten Termin.
pub(crate) fn search(
    store: &Store,
    query: &str,
    limit: u32,
    now: NaiveDateTime,
) -> Result<Vec<CalendarEvent>> {
    let words: Vec<String> = query.split_whitespace().map(|w| w.to_lowercase()).collect();
    if words.is_empty() {
        return Ok(vec![]);
    }
    let all: Vec<Stored> = {
        let mut st = store.conn.prepare(&format!(
            "SELECT {EVENT_COLUMNS} FROM events e JOIN calendars c ON c.id=e.calendar_id
             WHERE e.deleted=0 AND c.visible=1"
        ))?;
        let rows = st.query_map([], stored)?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    let replaced = replaced(store)?;
    let today = now.date();
    let (mut coming, mut past) = (vec![], vec![]);
    for mut st in all {
        let people: Vec<String> = st
            .ev
            .attendees
            .iter()
            .chain(std::iter::once(&st.ev.organizer))
            .map(|p| format!("{} {}", p.name, p.email))
            .collect();
        let hay = format!(
            "{}\n{}\n{}\n{}",
            st.ev.title,
            st.ev.location,
            st.ev.notes,
            people.join("\n")
        )
        .to_lowercase();
        if !words.iter().all(|w| hay.contains(w)) {
            continue;
        }
        if let Some(times) = replaced.get(&(st.calendar_id, st.ev.uid.clone())) {
            st.ev.exdates.extend(times);
        }
        let (begin, finish) = if st.ev.rrule.is_empty() {
            local_span(&st.ev)
        } else {
            // Der nächste Termin der Serie, sonst ihr letzter.
            let next = occurrences(&st.ev, today, today + Duration::days(800))
                .into_iter()
                .find(|(_, finish)| *finish > now);
            match next.or_else(|| {
                occurrences(
                    &st.ev,
                    today - Duration::days(800),
                    today + Duration::days(1),
                )
                .into_iter()
                .next_back()
            }) {
                Some(span) => span,
                None => continue,
            }
        };
        let view = event_view(&st, begin, finish);
        if finish > now {
            coming.push(view);
        } else {
            past.push(view);
        }
    }
    coming.sort_by(|a, b| (a.start, a.title.as_str()).cmp(&(b.start, b.title.as_str())));
    past.sort_by(|a, b| (b.start, a.title.as_str()).cmp(&(a.start, b.title.as_str())));
    coming.extend(past);
    coming.truncate(limit.clamp(1, 500) as usize);
    Ok(coming)
}

// ---------- Erinnerungen ----------

/// Neue Termine mit Uhrzeit erinnern eine Viertelstunde vorher.
pub(crate) const DEFAULT_REMINDER: i32 = 15;

/// Eine Erinnerung in Worten: „15 Minuten vorher“.
pub(crate) fn reminder_label(minutes: i32) -> String {
    let unit = |n: i32, one: &str, many: &str| {
        if n == 1 {
            format!("1 {one} vorher")
        } else {
            format!("{n} {many} vorher")
        }
    };
    match minutes {
        m if m < 0 => "Keine".into(),
        0 => "Zum Beginn".into(),
        m if m % 10_080 == 0 => unit(m / 10_080, "Woche", "Wochen"),
        m if m % 1_440 == 0 => unit(m / 1_440, "Tag", "Tage"),
        m if m % 60 == 0 => unit(m / 60, "Stunde", "Stunden"),
        m => unit(m, "Minute", "Minuten"),
    }
}

/// Die Auswahl im Termin. Hat der Termin einen anderen Wert (vom Server), steht er mit in der Liste.
pub(crate) fn reminder_choices(current: i32) -> Vec<ReminderChoice> {
    let mut list = vec![-1, 0, 5, 10, 15, 30, 60, 120, 1_440, 2_880, 10_080];
    let current = current.max(-1);
    if !list.contains(&current) {
        list.push(current);
        list[1..].sort_unstable();
    }
    list.into_iter()
        .map(|minutes| ReminderChoice {
            minutes,
            label: reminder_label(minutes),
        })
        .collect()
}

/// „in 15 Minuten“, „jetzt“, „seit 10 Minuten“.
fn distance(minutes: i64) -> String {
    let words = |n: i64| match n {
        1 => "1 Minute".to_string(),
        n if n < 60 => format!("{n} Minuten"),
        n if n < 120 => "1 Stunde".to_string(),
        n if n < 2_880 => format!("{} Stunden", n / 60),
        n => format!("{} Tagen", n / 1_440),
    };
    match minutes {
        0 => "jetzt".into(),
        m if m > 0 => format!("in {}", words(m)),
        m => format!("seit {}", words(-m)),
    }
}

/// Erinnerungen, die jetzt fällig sind: Der Zeitpunkt der Erinnerung ist erreicht, der Termin läuft noch
/// oder hat vor höchstens einer Viertelstunde angefangen, und sie wurde noch nicht weggeklickt.
pub(crate) fn due_reminders(store: &Store, now: NaiveDateTime) -> Result<Vec<Reminder>> {
    let today = now.date();
    let now_ts = local_ts(now);
    let mut out = Vec::new();
    // Weiter als vier Wochen im Voraus erinnert niemand.
    for st in candidates(store, today - Duration::days(1), today + Duration::days(29))? {
        let Some(minutes) = st.ev.reminder else {
            continue;
        };
        if st.my_status == "declined" {
            continue;
        }
        for (begin, finish) in occurrences(
            &st.ev,
            today - Duration::days(1),
            today + Duration::days(29),
        ) {
            let fire = begin - Duration::minutes(minutes);
            let until = finish.max(begin + Duration::minutes(15));
            if fire > now || now >= until {
                continue;
            }
            let start = local_ts(begin);
            let again: Option<i64> = store
                .conn
                .query_row(
                    "SELECT again_at FROM reminders_done WHERE event_id=?1 AND start_ts=?2",
                    params![st.id, start],
                    |r| r.get(0),
                )
                .optional()?;
            // 0 = erledigt, sonst der Zeitpunkt, ab dem noch einmal erinnert wird.
            if again.is_some_and(|at| at == 0 || at > now_ts) {
                continue;
            }
            let view = event_view(&st, begin, finish);
            let left = (begin - now).num_seconds().div_euclid(60)
                + i64::from((begin - now).num_seconds().rem_euclid(60) > 0);
            out.push(Reminder {
                event_id: st.id,
                start,
                title: view.title.clone(),
                when_label: view.when_label.clone(),
                location: view.location.clone(),
                color: view.color.clone(),
                distance: distance(left),
            });
        }
    }
    out.sort_by(|a, b| (a.start, a.title.as_str()).cmp(&(b.start, b.title.as_str())));
    Ok(out)
}

/// Wann die nächste Erinnerung fällig wird (Unix-Sekunden), 0 = keine in den nächsten vier Wochen.
/// Für Systeme, die die App zum richtigen Zeitpunkt wecken müssen (Android-Wecker). Schon fällige,
/// noch nicht weggeklickte Erinnerungen zählen nicht; die liefert [`due_reminders`].
pub(crate) fn next_reminder_at(store: &Store, now: NaiveDateTime) -> Result<i64> {
    let today = now.date();
    let now_ts = local_ts(now);
    let mut next: Option<i64> = None;
    let mut take = |t: i64| {
        if t > now_ts && next.is_none_or(|n| t < n) {
            next = Some(t);
        }
    };
    for st in candidates(store, today - Duration::days(1), today + Duration::days(29))? {
        let Some(minutes) = st.ev.reminder else {
            continue;
        };
        if st.my_status == "declined" {
            continue;
        }
        for (begin, finish) in occurrences(
            &st.ev,
            today - Duration::days(1),
            today + Duration::days(29),
        ) {
            let fire = begin - Duration::minutes(minutes);
            let until = finish.max(begin + Duration::minutes(15));
            if now >= until {
                continue;
            }
            let start = local_ts(begin);
            let again: Option<i64> = store
                .conn
                .query_row(
                    "SELECT again_at FROM reminders_done WHERE event_id=?1 AND start_ts=?2",
                    params![st.id, start],
                    |r| r.get(0),
                )
                .optional()?;
            match again {
                Some(0) => {}
                Some(at) if at > now_ts => take(at),
                _ => take(local_ts(fire)),
            }
        }
    }
    Ok(next.unwrap_or(0))
}

/// Eine Erinnerung ist gesehen. `again_minutes` > 0: in so vielen Minuten noch einmal erinnern.
pub(crate) fn reminder_done(
    store: &Store,
    event_id: i64,
    start: i64,
    again_minutes: u32,
    now: i64,
) -> Result<()> {
    let again_at = if again_minutes > 0 {
        now + i64::from(again_minutes) * 60
    } else {
        0
    };
    store.conn.execute(
        "INSERT INTO reminders_done (event_id, start_ts, again_at) VALUES (?1, ?2, ?3)
         ON CONFLICT(event_id, start_ts) DO UPDATE SET again_at=excluded.again_at",
        params![event_id, start, again_at],
    )?;
    // Alte Einträge braucht niemand mehr.
    store.conn.execute(
        "DELETE FROM reminders_done WHERE start_ts < ?1",
        params![now - 60 * 86_400],
    )?;
    Ok(())
}

// ---------- Bearbeiten ----------

/// Ein leerer Termin: eine Stunde ab `start`, oder ab der nächsten vollen Stunde.
pub(crate) fn new_draft(store: &Store, start: i64, now: DateTime<Local>) -> Result<EventDraft> {
    let begin = if start > 0 {
        let s = local_naive(start);
        if s.time() == NaiveTime::MIN {
            // Ein Tag aus der Monatsansicht: vormittags um neun.
            local_ts(s + Duration::hours(9))
        } else {
            start
        }
    } else {
        let n = now.naive_local();
        local_ts(midnight(n.date()) + Duration::hours(n.hour() as i64 + 1))
    };
    Ok(EventDraft {
        id: 0,
        calendar_id: default_calendar(store)?,
        title: String::new(),
        start: begin,
        end: begin + 3_600,
        all_day: false,
        location: String::new(),
        notes: String::new(),
        repeat: RepeatRule::None,
        reminder_minutes: DEFAULT_REMINDER,
        attendees: Vec::new(),
        can_invite: true,
        organizer: String::new(),
        series_id: 0,
        occurrence: 0,
    })
}

/// Der Stand einer Antwort, wie ihn die Oberfläche zeigt.
fn attendee_view(p: &Person) -> Attendee {
    let (status, label) = match p.status.as_str() {
        "ACCEPTED" => ("accepted", "Zugesagt"),
        "TENTATIVE" => ("tentative", "Vielleicht"),
        "DECLINED" => ("declined", "Abgesagt"),
        _ => ("", "Noch keine Antwort"),
    };
    Attendee {
        name: p.name.clone(),
        email: p.email.clone(),
        status: status.into(),
        status_label: label.into(),
    }
}

/// Lädt man selbst ein? Ja, wenn es keinen Einladenden gibt oder es eine eigene Adresse ist.
pub(crate) fn is_own(ev: &Ev, own: &std::collections::HashSet<String>) -> bool {
    ev.organizer.email.is_empty() || own.contains(&ev.organizer.email.to_lowercase())
}

pub(crate) fn draft_of(st: &Stored, own: &std::collections::HashSet<String>) -> EventDraft {
    let (start, end) = local_span(&st.ev);
    let mine = is_own(&st.ev, own);
    EventDraft {
        id: st.id,
        calendar_id: st.calendar_id,
        title: st.ev.title.clone(),
        start: local_ts(start),
        // Ganztägig: Für die Oberfläche zählt der letzte Tag, nicht der Tag danach.
        end: if st.ev.all_day {
            local_ts(midnight(last_day(start, end)))
        } else {
            local_ts(end)
        },
        all_day: st.ev.all_day,
        location: st.ev.location.clone(),
        notes: st.ev.notes.clone(),
        repeat: repeat_of(&st.ev.rrule),
        reminder_minutes: st
            .ev
            .reminder
            .map_or(-1, |m| m.clamp(0, i32::MAX as i64) as i32),
        attendees: st
            .ev
            .attendees
            .iter()
            // Man selbst steht als Einladender nicht noch einmal in der Liste.
            .filter(|p| !(mine && p.email.eq_ignore_ascii_case(&st.ev.organizer.email)))
            .map(attendee_view)
            .collect(),
        can_invite: mine,
        organizer: if mine {
            String::new()
        } else {
            st.ev.organizer.display()
        },
        series_id: 0,
        occurrence: 0,
    }
}

/// Speichert den Entwurf als neuen Termin oder ändert den bestehenden (ohne einladende Person).
#[cfg(test)]
pub(crate) fn save(store: &Store, draft: &EventDraft) -> Result<i64> {
    save_as(store, draft, None)
}

/// Eine Mailadresse aus der Eingabe: „Anna Schmidt <anna@example.org>“ oder nur die Adresse.
fn typed_person(name: &str, email: &str) -> Result<Person> {
    let raw = email.trim();
    let (mut name, mut address) = (name.trim().to_string(), raw.to_string());
    if let (Some(open), Some(close)) = (raw.rfind('<'), raw.rfind('>')) {
        if open < close {
            address = raw[open + 1..close].trim().to_string();
            if name.is_empty() {
                name = raw[..open].trim().trim_matches('"').trim().to_string();
            }
        }
    }
    let address = address.to_lowercase();
    let ok = address.split_once('@').is_some_and(|(local, domain)| {
        !local.is_empty() && domain.contains('.') && !address.contains(char::is_whitespace)
    });
    if !ok {
        return Err(Mail42Error::InvalidInput(format!(
            "„{raw}“ ist keine Mailadresse."
        )));
    }
    Ok(Person {
        name,
        email: address,
        status: "NEEDS-ACTION".into(),
    })
}

/// Speichert den Entwurf. `me`: wer einlädt, falls der Termin Teilnehmer bekommt und noch niemand einlädt.
pub(crate) fn save_as(store: &Store, draft: &EventDraft, me: Option<&Person>) -> Result<i64> {
    let title = draft.title.trim();
    if title.is_empty() {
        return Err(Mail42Error::InvalidInput(
            "Der Termin braucht einen Titel.".into(),
        ));
    }
    let previous = if draft.id != 0 {
        Some(get(store, draft.id)?)
    } else {
        None
    };
    // Ein einzelner Termin einer Serie: neu angelegt (ersetzt ein Vorkommen) oder schon vorhanden.
    let series = if draft.id == 0 && draft.series_id > 0 {
        Some(get(store, draft.series_id)?)
    } else {
        None
    };
    let single = series.is_some() || previous.as_ref().is_some_and(|p| !p.override_of.is_empty());
    if single {
        let kind = series
            .as_ref()
            .or(previous.as_ref())
            .is_some_and(|s| s.ev.all_day);
        if kind != draft.all_day {
            return Err(Mail42Error::InvalidInput(
                "Bei einem einzelnen Termin einer Serie lässt sich „Ganztägig“ nicht umstellen. Ändere dafür die ganze Serie.".into(),
            ));
        }
    }
    let (start, end) = if draft.all_day {
        let first = local_naive(draft.start).date();
        let last = local_naive(draft.end.max(draft.start)).date();
        (
            midnight(first).and_utc().timestamp(),
            midnight(last).and_utc().timestamp() + 86_400,
        )
    } else {
        if draft.end < draft.start {
            return Err(Mail42Error::InvalidInput(
                "Der Termin endet, bevor er anfängt.".into(),
            ));
        }
        (draft.start, draft.end)
    };
    let mut ev = previous.as_ref().map(|p| p.ev.clone()).unwrap_or_default();
    if let Some(master) = &series {
        ev = master.ev.clone();
        ev.uid = format!("{}{OVERRIDE_MARK}{}", master.ev.uid, draft.occurrence);
        ev.exdates.clear();
    }
    if ev.uid.is_empty() {
        ev.uid = new_uid();
    }
    ev.title = title.to_string();
    ev.start = start;
    ev.end = end;
    ev.all_day = draft.all_day;
    ev.location = draft.location.trim().to_string();
    ev.notes = draft.notes.replace("\r\n", "\n").trim().to_string();
    ev.reminder = (draft.reminder_minutes >= 0).then_some(draft.reminder_minutes as i64);
    // Teilnehmer: nur wenn man selbst einlädt. Wer schon geantwortet hat, behält seine Antwort.
    let own = store.own_addresses()?;
    if is_own(&ev, &own) && !single {
        let mut list: Vec<Person> = Vec::new();
        for a in &draft.attendees {
            let mut p = typed_person(&a.name, &a.email)?;
            if own.contains(&p.email) || list.iter().any(|x| x.email == p.email) {
                continue;
            }
            if let Some(old) = ev
                .attendees
                .iter()
                .find(|x| x.email.eq_ignore_ascii_case(&p.email))
            {
                p.status = if old.status.is_empty() {
                    "NEEDS-ACTION".into()
                } else {
                    old.status.clone()
                };
                if p.name.is_empty() {
                    p.name = old.name.clone();
                }
            }
            list.push(p);
        }
        ev.attendees = list;
        if ev.attendees.is_empty() {
            ev.organizer = Person::default();
        } else if ev.organizer.email.is_empty() {
            if let Some(me) = me {
                ev.organizer = Person {
                    name: me.name.clone(),
                    email: me.email.to_lowercase(),
                    status: String::new(),
                };
            }
        }
    }
    ev.rrule = if single {
        String::new()
    } else {
        rrule_of(draft.repeat, &ev.rrule)
    };
    if ev.rrule.is_empty() {
        ev.exdates.clear();
    }
    ev.sequence += i64::from(previous.is_some() || series.is_some());
    if let Some(master) = &series {
        // Der neue Einzeltermin liegt bei seiner Serie: gleicher Kalender, gleiche Datei auf dem Server.
        let id = put(
            store,
            master.calendar_id,
            &ev,
            &master.my_status,
            &master.href,
            &master.etag,
            false,
        )?;
        store.conn.execute(
            "UPDATE events SET override_of=?2, raw=?3 WHERE id=?1",
            params![id, master.ev.uid, master.raw],
        )?;
        touch_master(store, master)?;
        return Ok(id);
    }
    if let Some(p) = previous.as_ref().filter(|p| !p.override_of.is_empty()) {
        let id = put(store, p.calendar_id, &ev, "", &p.href, &p.etag, false)?;
        if let Some(master) = master_of(store, p)? {
            touch_master(store, &master)?;
        }
        return Ok(id);
    }
    let calendar_id = if draft.calendar_id != 0 {
        draft.calendar_id
    } else {
        default_calendar(store)?
    };
    let remote = is_remote(store, calendar_id);
    if let Some(p) = &previous {
        if p.calendar_id != calendar_id {
            // In einen anderen Kalender verschoben: dort neu anlegen, hier entfernen.
            delete(store, p.id)?;
            let id = put(store, calendar_id, &ev, &p.my_status, "", "", remote)?;
            store.set_setting("calendar_default", &calendar_id.to_string())?;
            return Ok(id);
        }
    }
    let (href, etag) = previous
        .as_ref()
        .map(|p| (p.href.clone(), p.etag.clone()))
        .unwrap_or_default();
    let id = put(store, calendar_id, &ev, "", &href, &etag, remote)?;
    store.set_setting("calendar_default", &calendar_id.to_string())?;
    Ok(id)
}

// ---------- Einladungen ----------

/// Trägt die Antwort eines Teilnehmers in den eigenen Termin ein. Gibt true zurück, wenn sich etwas geändert hat.
pub(crate) fn apply_reply(store: &Store, reply: &Ev) -> Result<bool> {
    let Some(who) = reply.attendees.first() else {
        return Ok(false);
    };
    let Some(mut st) = find_uid(store, &reply.uid)? else {
        return Ok(false);
    };
    if !is_own(&st.ev, &store.own_addresses()?) {
        return Ok(false);
    }
    let Some(entry) = st
        .ev
        .attendees
        .iter_mut()
        .find(|a| a.email.eq_ignore_ascii_case(&who.email))
    else {
        return Ok(false);
    };
    if who.status.is_empty() || entry.status == who.status {
        return Ok(false);
    }
    entry.status = who.status.clone();
    if entry.name.is_empty() {
        entry.name = who.name.clone();
    }
    let remote = is_remote(store, st.calendar_id);
    put(
        store,
        st.calendar_id,
        &st.ev,
        "",
        &st.href,
        &st.etag,
        remote,
    )?;
    Ok(true)
}

/// Der Text der Einladungsmail, für Programme ohne Kalender.
pub(crate) fn invitation_text(ev: &Ev, opening: &str) -> String {
    let (start, end) = local_span(ev);
    let mut text = format!(
        "{opening}\n\n{}\n{}\n",
        ev.title,
        when_label(start, end, ev.all_day)
    );
    let repeat = repeat_label(&ev.rrule);
    if !repeat.is_empty() {
        text.push_str(&format!("{repeat}\n"));
    }
    if !ev.location.is_empty() {
        text.push_str(&format!("Ort: {}\n", ev.location));
    }
    if !ev.notes.is_empty() {
        text.push_str(&format!("\n{}\n", ev.notes));
    }
    text
}

/// Der Kalenderteil einer Mail, wenn sie einen hat.
pub(crate) fn invite_text(raw: &[u8]) -> Option<String> {
    let m = crate::mime::parse(raw)?;
    m.parts.iter().find_map(|p| {
        let calendar = p.content_type().is_some_and(|ct| {
            let sub = ct.subtype().unwrap_or("");
            (ct.ctype().eq_ignore_ascii_case("text") && sub.eq_ignore_ascii_case("calendar"))
                || sub.eq_ignore_ascii_case("ics")
        }) || p
            .attachment_name()
            .is_some_and(|n| n.to_lowercase().ends_with(".ics"));
        if !calendar {
            return None;
        }
        let text = String::from_utf8_lossy(p.contents()).into_owned();
        text.contains("BEGIN:VEVENT").then_some(text)
    })
}

/// Termine mit Uhrzeit, die sich mit dem Zeitraum überschneiden (für „du hast da schon etwas“).
pub(crate) fn conflicts(store: &Store, ev: &Ev) -> Result<Vec<String>> {
    if ev.all_day {
        return Ok(vec![]);
    }
    let (start, end) = local_span(ev);
    let from = start.date();
    let to = end.date().succ_opt().unwrap_or(end.date());
    let mut out = vec![];
    for st in candidates(store, from, to)? {
        if st.ev.uid == ev.uid || st.ev.all_day || st.my_status == "declined" {
            continue;
        }
        for (s, e) in occurrences(&st.ev, from, to) {
            if s < end && e > start {
                out.push(format!("{} ({}–{})", st.ev.title, clock(s), clock(e)));
            }
        }
    }
    out.sort();
    out.dedup();
    Ok(out)
}

// ---------- Termin aus dem Text einer Mail erkennen ----------

/// Was im Text als Termin gemeint sein könnte.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct Found {
    pub start: NaiveDateTime,
    pub end: NaiveDateTime,
    pub all_day: bool,
}

fn number(chars: &[char], at: usize, max: usize) -> Option<(u32, usize)> {
    let mut end = at;
    while end < chars.len() && end - at < max && chars[end].is_ascii_digit() {
        end += 1;
    }
    if end == at || (end < chars.len() && chars[end].is_ascii_digit()) {
        return None;
    }
    let text: String = chars[at..end].iter().collect();
    Some((text.parse().ok()?, end))
}

/// Eine Uhrzeit ab `at`: „14:30“, „14.30 Uhr“, „14 Uhr“. Gibt Stunde, Minute und das Ende zurück.
fn time_at(chars: &[char], at: usize) -> Option<(u32, u32, usize)> {
    if at > 0 && (chars[at - 1].is_ascii_digit() || chars[at - 1] == '.' || chars[at - 1] == ':') {
        return None;
    }
    let (hour, after) = number(chars, at, 2)?;
    if hour > 23 {
        return None;
    }
    let rest = |from: usize| -> String {
        chars[from..chars.len().min(from + 5)]
            .iter()
            .collect::<String>()
            .to_lowercase()
    };
    if after < chars.len() && (chars[after] == ':' || chars[after] == '.') {
        if let Some((minute, end)) = number(chars, after + 1, 2) {
            if minute < 60 && end - after == 3 {
                let uhr = rest(end).trim_start().starts_with("uhr");
                // „14.30“ ohne „Uhr“ könnte auch ein Datum oder ein Betrag sein.
                if chars[after] == ':' || uhr {
                    return Some((hour, minute, end));
                }
            }
        }
        return None;
    }
    rest(after)
        .trim_start()
        .starts_with("uhr")
        .then_some((hour, 0, after))
}

/// Sucht ab `from` die nächste Uhrzeit, höchstens `reach` Zeichen weit.
fn next_time(chars: &[char], from: usize, reach: usize) -> Option<(u32, u32, usize)> {
    (from..chars.len().min(from + reach)).find_map(|i| time_at(chars, i))
}

/// „um 10“ ohne „Uhr“, höchstens `reach` Zeichen hinter `from`. Nur übliche Tageszeiten, und nicht,
/// wenn danach eine Einheit steht („um 10 Prozent“).
fn bare_hour(chars: &[char], from: usize, reach: usize) -> Option<(u32, u32, usize)> {
    for i in from..chars.len().min(from + reach) {
        let word_start = i == 0 || !chars[i - 1].is_alphanumeric();
        let um = chars[i..chars.len().min(i + 3)]
            .iter()
            .collect::<String>()
            .to_lowercase();
        if !word_start || um != "um " {
            continue;
        }
        let Some((hour, end)) = number(chars, i + 3, 2) else {
            continue;
        };
        if !(6..=22).contains(&hour) {
            continue;
        }
        let rest: String = chars[end..chars.len().min(end + 10)]
            .iter()
            .collect::<String>()
            .to_lowercase();
        let unit = [
            "%", "€", "prozent", "euro", "minute", "tage", "stück", "grad", "uhr",
        ]
        .iter()
        .any(|u| rest.trim_start().starts_with(u));
        let glued = rest
            .chars()
            .next()
            .is_some_and(|c| c.is_alphanumeric() || c == ':' || c == ',');
        let decimal =
            rest.starts_with('.') && rest.chars().nth(1).is_some_and(|c| c.is_ascii_digit());
        if unit || glued || decimal {
            continue;
        }
        return Some((hour, 0, end));
    }
    None
}

fn month_by_name(word: &str) -> Option<u32> {
    let w = word.to_lowercase();
    let names = [
        "jan", "feb", "mär", "apr", "mai", "jun", "jul", "aug", "sep", "okt", "nov", "dez",
    ];
    if w.len() < 3 {
        return None;
    }
    names
        .iter()
        .position(|n| w.starts_with(n) || (*n == "mär" && w.starts_with("maer")))
        .map(|i| i as u32 + 1)
}

/// Findet das erste Datum im Text, das heute oder später liegt, samt Uhrzeit, wenn eine dabeisteht.
/// Versteht „12.12.2026“, „12.12.“, „12. Dezember“, „heute“, „morgen“, „übermorgen“ und Wochentage.
pub(crate) fn detect(text: &str, today: NaiveDate) -> Option<Found> {
    let chars: Vec<char> = text.chars().collect();
    let lower: Vec<char> = text.to_lowercase().chars().collect();
    // Datum, wo es im Text anfängt und wo es aufhört.
    let mut dates: Vec<(NaiveDate, usize, usize)> = vec![];
    let future = |day: u32, month: u32, year: Option<i32>| -> Option<NaiveDate> {
        match year {
            Some(y) => NaiveDate::from_ymd_opt(if y < 100 { 2000 + y } else { y }, month, day),
            None => {
                let d = NaiveDate::from_ymd_opt(today.year(), month, day)?;
                if d < today {
                    NaiveDate::from_ymd_opt(today.year() + 1, month, day)
                } else {
                    Some(d)
                }
            }
        }
    };
    let mut i = 0;
    while i < chars.len() {
        let boundary = i == 0 || !(chars[i - 1].is_alphanumeric() || chars[i - 1] == '.');
        if boundary && chars[i].is_ascii_digit() {
            if let Some((day, after)) = number(&chars, i, 2) {
                if after < chars.len() && chars[after] == '.' && (1..=31).contains(&day) {
                    // 12.12.2026 oder 12.12.
                    if let Some((month, after_month)) = number(&chars, after + 1, 2) {
                        let dotted = after_month < chars.len() && chars[after_month] == '.';
                        let year = if dotted {
                            number(&chars, after_month + 1, 4)
                                .filter(|(_, e)| matches!(e - after_month - 1, 2 | 4))
                        } else {
                            None
                        };
                        let uhr: String = chars[after_month..chars.len().min(after_month + 5)]
                            .iter()
                            .collect::<String>()
                            .to_lowercase();
                        let is_time = !dotted && uhr.trim_start().starts_with("uhr");
                        if (dotted || year.is_some()) && !is_time {
                            let end = year.map(|(_, e)| e).unwrap_or(after_month + 1);
                            if let Some(d) = future(day, month, year.map(|(y, _)| y as i32)) {
                                dates.push((d, i, end));
                                i = end;
                                continue;
                            }
                        }
                    } else {
                        // 12. Dezember (2026)
                        let mut w = after + 1;
                        while w < chars.len() && chars[w] == ' ' {
                            w += 1;
                        }
                        let mut e = w;
                        while e < chars.len() && chars[e].is_alphabetic() {
                            e += 1;
                        }
                        let word: String = chars[w..e].iter().collect();
                        if let Some(month) = month_by_name(&word) {
                            let mut y = e;
                            while y < chars.len() && chars[y] == ' ' {
                                y += 1;
                            }
                            let year = number(&chars, y, 4).filter(|(_, end)| end - y == 4);
                            let end = year.map(|(_, end)| end).unwrap_or(e);
                            if let Some(d) = future(day, month, year.map(|(v, _)| v as i32)) {
                                dates.push((d, i, end));
                                i = end;
                                continue;
                            }
                        }
                    }
                }
            }
        }
        if boundary && lower.len() == chars.len() && lower[i].is_alphabetic() {
            let mut e = i;
            while e < lower.len() && lower[e].is_alphabetic() {
                e += 1;
            }
            let word: String = lower[i..e].iter().collect();
            let relative = match word.as_str() {
                "heute" => Some(0),
                "morgen" => {
                    // „morgen früh“ ja, „guten Morgen“ nein.
                    let before: String = lower[i.saturating_sub(7)..i].iter().collect();
                    (!before.trim_end().ends_with("guten") && chars[i].is_lowercase()).then_some(1)
                }
                "übermorgen" => Some(2),
                _ => WEEKDAYS
                    .iter()
                    .position(|d| d.to_lowercase() == word)
                    .map(|target| {
                        let now = today.weekday().num_days_from_monday() as i64;
                        let ahead = (target as i64 - now).rem_euclid(7);
                        if ahead == 0 {
                            7
                        } else {
                            ahead
                        }
                    }),
            };
            if let Some(days) = relative {
                dates.push((today + Duration::days(days), i, e));
            }
            i = e.max(i + 1);
            continue;
        }
        i += 1;
    }
    let (date, begin, after) = dates.into_iter().find(|(d, _, _)| *d >= today)?;
    // Die Uhrzeit steht meist hinter dem Datum, manchmal ohne „Uhr“ („am Dienstag um 10“), manchmal davor
    // („um 14 Uhr am Freitag“).
    let time = next_time(&chars, after, 30)
        .or_else(|| bare_hour(&chars, after, 30))
        .or_else(|| (begin.saturating_sub(30)..begin).find_map(|i| time_at(&chars, i)));
    match time {
        Some((hour, minute, end)) => {
            let start = date.and_hms_opt(hour, minute, 0)?;
            // „bis 16 Uhr“ oder „14:00-15:30“ direkt dahinter ist das Ende.
            let tail: String = chars[end..chars.len().min(end + 12)]
                .iter()
                .collect::<String>()
                .to_lowercase();
            let tail = tail.trim_start().trim_start_matches("uhr").trim_start();
            let ranged = tail.starts_with("bis") || tail.starts_with('-') || tail.starts_with('–');
            let finish = ranged
                .then(|| next_time(&chars, end, 16))
                .flatten()
                .and_then(|(h, m, _)| date.and_hms_opt(h, m, 0))
                .filter(|e| *e > start)
                .unwrap_or(start + Duration::hours(1));
            Some(Found {
                start,
                end: finish,
                all_day: false,
            })
        }
        None => Some(Found {
            start: midnight(date),
            end: midnight(date),
            all_day: true,
        }),
    }
}

/// Ein Termin, nach dem eine Mail fragt oder den sie ankündigt, samt dem Satz, in dem er steht.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Suggestion {
    pub found: Found,
    pub quote: String,
    /// Der Absender fragt („Haben Sie am … Zeit?“), statt etwas anzukündigen.
    pub question: bool,
}

/// Der eigene Text einer Mail: ohne zitierte Antworten, ohne das, was nach dem Gruß kommt.
/// Eine kurze Antwort, die nur zustimmt („Ok, danke“, „Passt“, „Geht klar“, „Bestätigt“).
fn confirms(own: &str) -> bool {
    let lower = own.to_lowercase();
    if lower.split_whitespace().count() > 60 {
        return false;
    }
    let words: Vec<&str> = lower.split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()).collect();
    ["ok", "okay", "passt", "einverstanden", "bestätigt", "bestätige", "gerne", "perfekt", "prima", "super", "klar"]
        .iter()
        .any(|w| words.contains(w))
        || lower.contains("geht klar")
        || lower.contains("so machen wir")
}

/// Die direkt zitierte, vorige Mail (ohne „>“ und ohne den Kopf „Am … schrieb“), bis zum nächsten Zitatkopf.
fn quoted_part(text: &str) -> String {
    let mut out = vec![];
    let mut inside = false;
    for line in text.lines() {
        let t = line.trim();
        let lower = t.to_lowercase();
        let head = (lower.starts_with("-----") && lower.contains("nachricht"))
            || lower.starts_with("-----original")
            || (lower.starts_with("am ") && lower.contains("schrieb"))
            || (lower.starts_with("on ") && lower.ends_with("wrote:"))
            || lower.starts_with("von: ")
            || lower.starts_with("from: ");
        if head {
            if inside && !out.is_empty() {
                break;
            }
            inside = true;
            continue;
        }
        if t.starts_with('>') {
            inside = true;
            let inner = t.trim_start_matches(|c: char| c == '>' || c == ' ');
            let il = inner.to_lowercase();
            if (il.starts_with("am ") && il.contains("schrieb")) || il.starts_with("von: ") {
                break;
            }
            out.push(inner.to_string());
        } else if inside {
            // Kopfzeilen der zitierten Mail (An:, Betreff:, Gesendet:) gehören nicht zum Text.
            if ["an: ", "to: ", "betreff: ", "subject: ", "gesendet: ", "sent: ", "datum: ", "date: ", "cc: "]
                .iter()
                .any(|h| lower.starts_with(h))
            {
                continue;
            }
            out.push(t.to_string());
        }
    }
    out.join("\n")
}

fn own_lines(text: &str) -> Vec<&str> {
    let mut out = vec![];
    for line in text.lines() {
        let t = line.trim();
        let lower = t.to_lowercase();
        if t.starts_with('>') {
            continue;
        }
        let quoted_head = (lower.starts_with("-----") && lower.contains("nachricht"))
            || lower.starts_with("-----original")
            || (lower.starts_with("am ") && lower.contains("schrieb"))
            || (lower.starts_with("on ") && lower.ends_with("wrote:"))
            || lower.starts_with("von: ")
            || lower.starts_with("from: ");
        let closing = t == "--"
            || [
                "mit freundlichen grüßen",
                "mit freundlichem gruß",
                "freundliche grüße",
                "viele grüße",
                "beste grüße",
                "liebe grüße",
                "herzliche grüße",
                "mfg",
                "gruß",
                "grüße",
            ]
            .iter()
            .any(|g| lower.starts_with(g));
        if quoted_head || closing {
            break;
        }
        out.push(t);
    }
    out
}

/// Zerlegt eine Zeile in Sätze. Der Punkt in „12.12.“ oder „14.30 Uhr“ beendet keinen Satz.
fn sentences(line: &str) -> Vec<String> {
    let chars: Vec<char> = line.chars().collect();
    let mut out = vec![];
    let mut current = String::new();
    for (i, c) in chars.iter().enumerate() {
        current.push(*c);
        let last = i + 1 == chars.len();
        let space_next = last || chars[i + 1] == ' ';
        let end = match c {
            '?' | '!' => true,
            '.' => space_next && i > 0 && !chars[i - 1].is_ascii_digit(),
            _ => false,
        };
        if end || last {
            let s = current.trim().to_string();
            if !s.is_empty() {
                out.push(s);
            }
            current.clear();
        }
    }
    out
}

/// Kürzt einen Satz für die Anzeige.
fn short(sentence: &str) -> String {
    if sentence.chars().count() > 160 {
        sentence.chars().take(159).collect::<String>() + "…"
    } else {
        sentence.to_string()
    }
}

/// Findet in einer Mail den Termin, um den es geht. Zurückhaltend: Ein Datum allein reicht nicht, es muss
/// nach einem Termin klingen. Rechnungen, Fristen und Lieferungen bleiben unbeachtet.
/// `written`: der Tag, an dem die Mail geschrieben wurde („morgen“ zählt von dort). `today`: heute.
pub(crate) fn suggest(
    subject: &str,
    text: &str,
    written: NaiveDate,
    today: NaiveDate,
) -> Option<Suggestion> {
    const AGAINST: [&str; 16] = [
        "rechnung",
        "zahlbar",
        "zahlung",
        "fällig",
        "überweis",
        "gültig",
        "skonto",
        "mahnung",
        "abbuch",
        "lastschrift",
        "versand",
        "zugestellt",
        "sendung",
        "geliefert",
        "lieferung",
        "abmelden",
    ];
    const STEMS: [&str; 29] = [
        "termin",
        "ruf",
        "rückruf",
        "sprech",
        "treff",
        "besprech",
        "passt",
        "passen",
        "vorbei",
        "komm",
        "besuch",
        "telefon",
        "anruf",
        "meeting",
        "abnahme",
        "wartung",
        "besichtig",
        "montage",
        "inbetriebnahme",
        "schulung",
        "einweisung",
        "begehung",
        "aufmaß",
        "techniker",
        "monteur",
        "verabred",
        "vorschlag",
        "einlad",
        "vorstellung",
    ];
    const ASKING: [&str; 8] = [
        "zeit",
        "passt",
        "passen",
        "vorschlag",
        "möglich",
        "können wir",
        "hätten sie",
        "haben sie",
    ];
    // Rückblick statt Verabredung: „wie am Montag besprochen“, „danke für den Termin am Freitag“.
    const LOOKING_BACK: [&str; 7] = [
        "besprochen",
        "danke für",
        "vielen dank",
        "gestern",
        "letzten ",
        "letzte woche",
        "vergangen",
    ];
    let mut candidates: Vec<Suggestion> = vec![];
    // Der letzte Vorschlag ohne Uhrzeit und in welchem Satz er stand: Die Uhrzeit folgt oft im nächsten
    // Satz („Der 9. Dezember passt. Können Sie um 7 Uhr da sein?“).
    let mut open_day: Option<(usize, usize)> = None;
    let mut all: Vec<String> = sentences(subject.trim());
    for line in own_lines(text) {
        all.extend(sentences(line));
    }
    for (n, sentence) in all.iter().enumerate() {
        let lower = sentence.to_lowercase();
        if AGAINST.iter().any(|w| lower.contains(w)) {
            continue;
        }
        let question = lower.contains('?') || ASKING.iter().any(|a| lower.contains(a));
        let Some(found) = detect(sentence, written) else {
            // Kein Datum, aber eine Uhrzeit gleich nach einem Satz mit Datum: Die beiden gehören zusammen.
            if let Some((at, index)) = open_day.filter(|(at, _)| n - at <= 2) {
                let chars: Vec<char> = sentence.chars().collect();
                let time = (0..chars.len())
                    .find_map(|i| time_at(&chars, i))
                    .or_else(|| bare_hour(&chars, 0, chars.len()));
                if let Some((hour, minute, _)) = time {
                    let c = &mut candidates[index];
                    if let Some(start) = c.found.start.date().and_hms_opt(hour, minute, 0) {
                        c.found = Found {
                            start,
                            end: start + Duration::hours(1),
                            all_day: false,
                        };
                        c.quote = short(&format!("{} {}", all[at], sentence));
                        c.question |= question;
                        open_day = None;
                    }
                }
            }
            continue;
        };
        // Schon vorbei oder weiter weg, als man plant: kein Vorschlag.
        if found.start.date() < today || found.start.date() > today + Duration::days(550) {
            continue;
        }
        let words: Vec<&str> = lower
            .split(|c: char| !c.is_alphabetic())
            .filter(|w| !w.is_empty())
            .collect();
        let about = words
            .iter()
            .any(|w| *w == "zeit" || *w == "call" || STEMS.iter().any(|s| w.starts_with(s)));
        let back = LOOKING_BACK.iter().any(|w| lower.contains(w));
        if (about && !(found.all_day && back)) || (!found.all_day && question) {
            if found.all_day {
                open_day = Some((n, candidates.len()));
            }
            candidates.push(Suggestion {
                found,
                quote: short(sentence),
                question,
            });
        }
    }
    // Ein Satz mit Uhrzeit sagt mehr als einer, der nur den Tag nennt.
    let timed = candidates.iter().position(|c| !c.found.all_day);
    Some(candidates.swap_remove(timed.or((!candidates.is_empty()).then_some(0))?))
}

/// Was der Benutzer zu dem Vorschlag in einer Mail entschieden hat: (`entered` oder `dismissed`, Termin).
pub(crate) fn hint_state(store: &Store, message_id: i64) -> Result<Option<(String, i64)>> {
    Ok(store
        .conn
        .query_row(
            "SELECT state, event_id FROM event_hints WHERE message_id=?1",
            [message_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?)
}

pub(crate) fn set_hint_state(
    store: &Store,
    message_id: i64,
    state: &str,
    event_id: i64,
) -> Result<()> {
    store.conn.execute(
        "INSERT INTO event_hints (message_id, state, event_id) VALUES (?1, ?2, ?3)
         ON CONFLICT(message_id) DO UPDATE SET state=?2, event_id=?3",
        params![message_id, state, event_id],
    )?;
    Ok(())
}

/// Die Frage „Soll das in den Kalender?“ zu einer Mail, oder nichts, wenn sie von keinem Termin handelt
/// oder der Benutzer schon abgewinkt hat. `written` ist der Zeitpunkt der Mail.
pub(crate) fn mail_hint(
    store: &Store,
    message_id: i64,
    subject: &str,
    text: &str,
    sender: &str,
    written: i64,
    now: DateTime<Local>,
) -> Result<Option<EventHint>> {
    if store.setting("ui.event_hints").as_deref() == Some("0") {
        return Ok(None);
    }
    let state = hint_state(store, message_id)?;
    if let Some((kind, event_id)) = &state {
        if kind == "dismissed" {
            return Ok(None);
        }
        // Eingetragen: nur noch zeigen, wo der Termin jetzt steht. Wurde er gelöscht, ist Ruhe.
        let Ok(st) = get(store, *event_id) else {
            return Ok(None);
        };
        let (start, end) = local_span(&st.ev);
        return Ok(Some(EventHint {
            headline: "Im Kalender eingetragen".into(),
            when_label: when_label(start, end, st.ev.all_day),
            quote: String::new(),
            conflict: String::new(),
            entered: true,
            event_id: st.id,
            draft: draft_of(&st, &store.own_addresses()?),
            undated: false,
        }));
    }
    let today = now.date_naive();
    // Bitte um einen Termin vor Ort (Begehung, Besichtigung, Aufmaß): Ort und Firma aus der Signatur.
    let visit = site_visit(subject, text);
    let own_text = crate::order::request(text);
    let place = crate::order::address(&own_text);
    // Kai 12.12.2026: „Ok, danke Ihnen.“ auf einen Terminvorschlag bestätigt den Termin aus der zitierten
    // Mail. Dann gilt das Datum von dort, und die Frage sagt, dass er noch nicht eingetragen ist.
    let mut confirmed = false;
    let found = suggest(subject, text, local_naive(written).date(), today).or_else(|| {
        if !confirms(&own_text) {
            return None;
        }
        let earlier = quoted_part(text);
        let f = suggest(subject, &earlier, local_naive(written).date(), today)?;
        confirmed = true;
        Some(f)
    });
    // Steht zu der Zeit schon ein Termin im Kalender, wird nicht gefragt, sondern nur gezeigt, wo er steht.
    if let Some(f) = &found {
        let start = local_ts(f.found.start);
        let near: Option<i64> = store
            .conn
            .query_row(
                "SELECT id FROM events WHERE deleted=0 AND ABS(start_ts - ?1) <= 900 ORDER BY ABS(start_ts - ?1) LIMIT 1",
                [start],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(st) = near.and_then(|id| get(store, id).ok()) {
            let (start, end) = local_span(&st.ev);
            return Ok(Some(EventHint {
                headline: format!("Steht schon im Kalender: {}", st.ev.title).trim_end_matches([':', ' ']).to_string(),
                when_label: when_label(start, end, st.ev.all_day),
                quote: String::new(),
                conflict: String::new(),
                entered: true,
                event_id: st.id,
                draft: draft_of(&st, &store.own_addresses()?),
                undated: false,
            }));
        }
    }
    let Some(found) = found else {
        let Some(quote) = visit else {
            return Ok(None);
        };
        // Kein Datum genannt: Platzhalter am nächsten Werktag um neun, die App öffnet damit den Dialog.
        let mut day = today + Duration::days(1);
        while matches!(day.weekday(), Weekday::Sat | Weekday::Sun) {
            day += Duration::days(1);
        }
        let start = midnight(day) + Duration::hours(9);
        let mut draft = draft_from_mail(store, subject, "", now)?;
        let company = crate::order::company(&own_text);
        let who = if company.is_empty() { sender.to_string() } else { company };
        draft.title = format!("Begehung {who}").trim().to_string();
        draft.start = local_ts(start);
        draft.end = local_ts(start + Duration::hours(1));
        draft.all_day = false;
        draft.reminder_minutes = DEFAULT_REMINDER;
        draft.location = place.clone();
        let phone = crate::order::phone(&own_text);
        let mut notes = format!("„{quote}“\n\nAus der Mail von {sender}");
        if !phone.is_empty() {
            notes.push_str(&format!("\nTelefon: {phone}"));
        }
        draft.notes = notes;
        return Ok(Some(EventHint {
            headline: "Anfrage für einen Termin vor Ort".into(),
            when_label: "Noch kein Datum genannt".into(),
            quote,
            conflict: String::new(),
            entered: false,
            event_id: 0,
            draft,
            undated: true,
        }));
    };
    let mut draft = draft_from_mail(store, subject, "", now)?;
    draft.title = event_title(&draft.title, text, sender);
    if visit.is_some() && draft.location.is_empty() {
        draft.location = place;
    }
    draft.start = local_ts(found.found.start);
    draft.end = local_ts(found.found.end);
    draft.all_day = found.found.all_day;
    draft.reminder_minutes = if draft.all_day { -1 } else { DEFAULT_REMINDER };
    draft.notes = format!("{}\n\nAus der Mail von {sender}", found.quote);
    let probe = Ev {
        start: draft.start,
        end: draft.end,
        all_day: draft.all_day,
        ..Ev::default()
    };
    let busy = conflicts(store, &probe)?;
    let end_shown = if found.found.all_day {
        found.found.end + Duration::days(1)
    } else {
        found.found.end
    };
    Ok(Some(EventHint {
        headline: if confirmed {
            "Bestätigter Termin, noch nicht im Kalender".into()
        } else if found.question {
            "Terminanfrage".into()
        } else {
            "Termin".into()
        },
        when_label: when_label(found.found.start, end_shown, found.found.all_day),
        quote: found.quote,
        conflict: match busy.len() {
            0 => String::new(),
            1 => format!("Überschneidet sich mit {}", busy[0]),
            n => format!("Überschneidet sich mit {} und {} weiteren", busy[0], n - 1),
        },
        entered: false,
        event_id: 0,
        draft,
        undated: false,
    }))
}

/// Kai 27.12.2026: Der Termin hieß wie der Betreff („Re: leider...“). Jetzt schaut Mail42 in die Mail und
/// ihren Verlauf, worum es geht (Wartung, Montage, Begehung …), und nennt den Termin danach mit dem Namen
/// des Absenders. Ein Betreff, der etwas sagt, bleibt; ein leerer oder nichtssagender wird ersetzt.
pub(crate) fn event_title(subject: &str, text: &str, sender: &str) -> String {
    const KINDS: [(&str, &str); 26] = [
        ("begehung", "Begehung"),
        ("besichtigung", "Besichtigung"),
        ("aufmaß", "Aufmaß"),
        ("aufmass", "Aufmaß"),
        ("ortstermin", "Ortstermin"),
        ("vor-ort", "Termin vor Ort"),
        ("vor ort", "Termin vor Ort"),
        ("wartung", "Wartung"),
        ("inspektion", "Inspektion"),
        ("montage", "Montage"),
        ("installation", "Installation"),
        ("einbau", "Einbau"),
        ("inbetriebnahme", "Inbetriebnahme"),
        ("reparatur", "Reparatur"),
        ("störung", "Störung"),
        ("austausch", "Austausch"),
        ("einweisung", "Einweisung"),
        ("übergabe", "Übergabe"),
        ("abnahme", "Abnahme"),
        ("schulung", "Schulung"),
        ("beratung", "Beratung"),
        ("besprechung", "Besprechung"),
        ("meeting", "Besprechung"),
        ("rückruf", "Rückruf"),
        ("telefonat", "Telefonat"),
        ("anruf", "Telefonat"),
    ];
    const EMPTY: [&str; 22] = [
        "leider", "termin", "terminvorschlag", "neuer termin", "terminabsprache", "terminbestätigung", "hallo",
        "frage", "kurze frage", "anfrage", "info", "information", "danke", "vielen dank", "rückmeldung", "antwort",
        "ihre nachricht", "ihre anfrage", "nachricht", "bitte", "ok", "erinnerung",
    ];
    let clean: String = subject.trim().trim_end_matches(['.', '…', ' ', '!', '?', ':']).to_string();
    let low = clean.to_lowercase();
    let weak = clean.chars().filter(|c| c.is_alphanumeric()).count() < 4
        || EMPTY.contains(&low.as_str())
        || subject.contains("...")
        || subject.contains('…');
    // Was steht in der Mail selbst, dann im zitierten Verlauf, dann im Betreff?
    let own = crate::order::request(text).to_lowercase();
    let all = text.to_lowercase();
    let kind = [own.as_str(), all.as_str(), low.as_str()].iter().find_map(|t| {
        KINDS
            .iter()
            .filter_map(|(w, k)| t.find(w).map(|i| (i, *k)))
            .min_by_key(|(i, _)| *i)
            .map(|(_, k)| k)
    });
    let who = sender.trim();
    let with = |base: &str| if who.is_empty() { base.to_string() } else { format!("{base} {who}") };
    if !weak {
        // Der Betreff sagt schon etwas: so bleibt er.
        return clean;
    }
    match kind {
        Some(k) => with(k),
        None if who.is_empty() => "Termin".to_string(),
        None => format!("Termin mit {who}"),
    }
}

/// Klingt die Mail nach der Bitte um einen Termin vor Ort (Begehung, Besichtigung, Aufmaß …)?
/// Gibt dann den Satz zurück, in dem das steht. Zitierte ältere Mails zählen nicht.
pub(crate) fn site_visit(subject: &str, text: &str) -> Option<String> {
    const WORDS: [&str; 16] = [
        "begehung",
        "besichtigung",
        "vor-ort-termin",
        "vor ort termin",
        "vor-ort termin",
        "termin vor ort",
        "vor ort anschauen",
        "vor ort ansehen",
        "ortstermin",
        "aufmaß",
        "aufmass",
        "beratungstermin",
        "vorbeikommen",
        "vorbei kommen",
        "termin vereinbaren",
        "termin ausmachen",
    ];
    let own = crate::order::request(text);
    let hit = |t: &str| {
        let low = t.to_lowercase();
        WORDS.iter().any(|w| low.contains(w))
    };
    // Der Satz aus dem Text, sonst der Betreff.
    for line in own.lines() {
        let line = line.trim();
        if line.is_empty() || !hit(line) {
            continue;
        }
        let sentence = line
            .split_inclusive(['.', '?', '!'])
            .find(|s| hit(s))
            .unwrap_or(line)
            .trim();
        return Some(sentence.chars().take(160).collect());
    }
    hit(subject).then(|| subject.trim().to_string())
}

/// Ein Terminvorschlag aus einer Mail: Betreff als Titel, das erkannte Datum, sonst morgen um neun.
pub(crate) fn draft_from_mail(
    store: &Store,
    subject: &str,
    text: &str,
    now: DateTime<Local>,
) -> Result<EventDraft> {
    let today = now.date_naive();
    let found = detect(&format!("{subject}\n{text}"), today);
    let mut title = subject.trim();
    loop {
        let lower = title.to_lowercase();
        let cut = ["aw:", "re:", "wg:", "fwd:", "fw:"]
            .iter()
            .find(|p| lower.starts_with(**p));
        match cut {
            Some(p) => title = title[p.len()..].trim_start(),
            None => break,
        }
    }
    let (start, end, all_day) = match found {
        Some(f) => (f.start, f.end, f.all_day),
        None => {
            let s = midnight(today + Duration::days(1)) + Duration::hours(9);
            (s, s + Duration::hours(1), false)
        }
    };
    let notes: String = text.trim().chars().take(600).collect();
    Ok(EventDraft {
        id: 0,
        calendar_id: default_calendar(store)?,
        title: title.to_string(),
        start: local_ts(start),
        end: local_ts(end),
        all_day,
        location: String::new(),
        notes,
        repeat: RepeatRule::None,
        reminder_minutes: if all_day { -1 } else { DEFAULT_REMINDER },
        attendees: Vec::new(),
        can_invite: true,
        organizer: String::new(),
        series_id: 0,
        occurrence: 0,
    })
}

// ---------- Beispieltermine für das Demo-Postfach ----------

pub(crate) fn create_demo(store: &Store, now: DateTime<Local>) -> Result<()> {
    let own = local_calendar(store)?;
    let has_team: Option<i64> = store
        .conn
        .query_row(
            "SELECT id FROM calendars WHERE source_id=0 AND name='Team'",
            [],
            |r| r.get(0),
        )
        .optional()?;
    let team = match has_team {
        Some(id) => id,
        None => add_calendar(store, 0, "Team", COLORS[1], "")?,
    };
    let today = now.date_naive();
    let at = |days: i64, h: u32, m: u32| {
        local_ts(
            (today + Duration::days(days))
                .and_hms_opt(h, m, 0)
                .unwrap_or_default(),
        )
    };
    let day = |days: i64| midnight(today + Duration::days(days)).and_utc().timestamp();
    let monday = -(today.weekday().num_days_from_monday() as i64);
    struct Demo(
        i64,
        &'static str,
        &'static str,
        i64,
        i64,
        bool,
        &'static str,
        &'static str,
    );
    let list = [
        Demo(
            own,
            "demo-mittag",
            "Mittag mit Thomas",
            at(0, 12, 30),
            at(0, 13, 30),
            false,
            "Zur Linde",
            "",
        ),
        Demo(
            own,
            "demo-wartung",
            "Wartung Brandmeldeanlage",
            at(1, 8, 0),
            at(1, 10, 0),
            false,
            "Rathaus, Technikraum",
            "",
        ),
        Demo(
            own,
            "demo-angebot",
            "Angebot Kita Nord abgeben",
            day(3),
            day(4),
            true,
            "",
            "",
        ),
        Demo(
            own,
            "demo-video",
            "Inbetriebnahme Videoanlage",
            at(6, 13, 0),
            at(6, 16, 0),
            false,
            "Autohaus Berger",
            "",
        ),
        Demo(
            team,
            "demo-runde",
            "Team-Runde",
            at(monday - 28, 9, 0),
            at(monday - 28, 9, 30),
            false,
            "Besprechungsraum",
            "FREQ=WEEKLY",
        ),
        Demo(
            team,
            "demo-urlaub",
            "Simone im Urlaub",
            day(9),
            day(12),
            true,
            "",
            "",
        ),
    ];
    for Demo(calendar, uid, title, start, end, all_day, location, rrule) in list {
        let ev = Ev {
            uid: format!("{uid}@mail42.example"),
            title: title.into(),
            start,
            end,
            all_day,
            location: location.into(),
            rrule: rrule.into(),
            ..Ev::default()
        };
        put(store, calendar, &ev, "", "", "", false)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn d(y: i32, m: u32, day: u32) -> NaiveDate {
        NaiveDate::from_ymd_opt(y, m, day).unwrap()
    }

    const INVITE: &str = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nMETHOD:REQUEST\r\nBEGIN:VEVENT\r\nUID:abc@example\r\n\
DTSTART:20261202T090000Z\r\nDTEND:20261202T103000Z\r\nSUMMARY:Baubesprechung\\, Neubau\r\n Kita\r\n\
LOCATION:Rathaus\\; Raum 2\r\nORGANIZER;CN=\"Weber, Thomas\":mailto:T.Weber@example.org\r\n\
ATTENDEE;CN=Kai;PARTSTAT=NEEDS-ACTION:mailto:kai@mail42.example\r\n\
BEGIN:VALARM\r\nTRIGGER:-PT15M\r\nDESCRIPTION:Erinnerung\r\nEND:VALARM\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";

    #[test]
    fn reads_an_invitation() {
        let ics = parse_ics(INVITE);
        assert_eq!(ics.method, "REQUEST");
        let ev = &ics.events[0];
        assert_eq!(ev.uid, "abc@example");
        assert_eq!(ev.title, "Baubesprechung, NeubauKita");
        assert_eq!(ev.location, "Rathaus; Raum 2");
        assert_eq!(ev.end - ev.start, 5400);
        assert_eq!(ev.organizer.name, "Weber, Thomas");
        assert_eq!(ev.organizer.email, "t.weber@example.org");
        assert_eq!(ev.attendees[0].status, "NEEDS-ACTION");
        assert_eq!(
            ev.notes, "",
            "die Beschreibung des Alarms gehört nicht zum Termin"
        );
    }

    #[test]
    fn writes_what_it_reads() {
        let mut ev = parse_ics(INVITE).events.remove(0);
        ev.notes = "Zeile eins\nZeile zwei, mit Komma und einem sehr langen Text, der ganz sicher umbrochen werden muss, äöü".into();
        ev.rrule = "FREQ=WEEKLY;BYDAY=MO,WE".into();
        let text = write_ics(&ev, Some("REPLY"), 1_800_000_000);
        assert!(text.lines().all(|l| l.len() <= 75), "{text}");
        let back = parse_ics(&text);
        assert_eq!(back.method, "REPLY");
        let b = &back.events[0];
        assert_eq!((b.start, b.end), (ev.start, ev.end));
        assert_eq!(b.notes, ev.notes);
        assert_eq!(b.title, ev.title);
        assert_eq!(b.rrule, ev.rrule);
        assert_eq!(b.organizer, ev.organizer);
        assert_eq!(b.attendees, ev.attendees);
    }

    #[test]
    fn all_day_and_duration() {
        let ics = parse_ics(
            "BEGIN:VEVENT\nUID:1\nDTSTART;VALUE=DATE:20261224\nDTEND;VALUE=DATE:20261227\nSUMMARY:Frei\nEND:VEVENT\n\
BEGIN:VEVENT\nUID:2\nDTSTART:20261224T100000Z\nDURATION:PT1H30M\nEND:VEVENT\n\
BEGIN:VEVENT\nUID:3\nDTSTART;VALUE=DATE:20261231\nEND:VEVENT\n",
        );
        assert!(ics.events[0].all_day);
        let occ = occurrences(&ics.events[0], d(2026, 12, 1), d(2027, 1, 1));
        assert_eq!(occ.len(), 1);
        assert_eq!(last_day(occ[0].0, occ[0].1), d(2026, 12, 26));
        assert_eq!(ics.events[1].end - ics.events[1].start, 5400);
        assert_eq!(ics.events[2].end - ics.events[2].start, 86_400);
        let text = write_ics(&ics.events[0], None, 0);
        assert!(text.contains("DTSTART;VALUE=DATE:20261224"));
        assert!(text.contains("DTEND;VALUE=DATE:20261227"));
    }

    fn ev(start: NaiveDateTime, minutes: i64, rrule: &str) -> Ev {
        Ev {
            uid: "x".into(),
            start: local_ts(start),
            end: local_ts(start + Duration::minutes(minutes)),
            rrule: rrule.into(),
            ..Ev::default()
        }
    }

    #[test]
    fn weekly_with_days_count_and_exception() {
        // Montag, 2. November 2026
        let start = d(2026, 11, 2).and_hms_opt(9, 0, 0).unwrap();
        let mut e = ev(start, 30, "FREQ=WEEKLY;BYDAY=MO,TH;COUNT=5");
        let all = occurrences(&e, d(2026, 11, 1), d(2027, 1, 1));
        let days: Vec<u32> = all.iter().map(|(s, _)| s.day()).collect();
        assert_eq!(days, vec![2, 5, 9, 12, 16]);
        e.exdates = vec![local_ts(d(2026, 11, 9).and_hms_opt(9, 0, 0).unwrap())];
        let days: Vec<u32> = occurrences(&e, d(2026, 11, 1), d(2027, 1, 1))
            .iter()
            .map(|(s, _)| s.day())
            .collect();
        assert_eq!(days, vec![2, 5, 12, 16]);
        // Nur ein Ausschnitt
        assert_eq!(occurrences(&e, d(2026, 11, 10), d(2026, 11, 13)).len(), 1);
    }

    #[test]
    fn daily_until_monthly_and_yearly() {
        let start = d(2026, 1, 31).and_hms_opt(8, 0, 0).unwrap();
        let daily = ev(start, 60, "FREQ=DAILY;INTERVAL=2;UNTIL=20260206T235959Z");
        assert_eq!(occurrences(&daily, d(2026, 1, 1), d(2026, 3, 1)).len(), 4);
        let monthly = ev(start, 60, "FREQ=MONTHLY");
        let months: Vec<u32> = occurrences(&monthly, d(2026, 1, 1), d(2026, 8, 1))
            .iter()
            .map(|(s, _)| s.month())
            .collect();
        assert_eq!(months, vec![1, 3, 5, 7], "Monate ohne 31. fallen aus");
        let second_tuesday = ev(
            d(2026, 1, 13).and_hms_opt(8, 0, 0).unwrap(),
            60,
            "FREQ=MONTHLY;BYDAY=2TU",
        );
        let days: Vec<u32> = occurrences(&second_tuesday, d(2026, 1, 1), d(2026, 4, 1))
            .iter()
            .map(|(s, _)| s.day())
            .collect();
        assert_eq!(days, vec![13, 10, 10]);
        let last_friday = ev(
            d(2026, 1, 30).and_hms_opt(8, 0, 0).unwrap(),
            60,
            "FREQ=MONTHLY;BYDAY=-1FR",
        );
        let days: Vec<u32> = occurrences(&last_friday, d(2026, 1, 1), d(2026, 4, 1))
            .iter()
            .map(|(s, _)| s.day())
            .collect();
        assert_eq!(days, vec![30, 27, 27]);
        let yearly = ev(start, 60, "FREQ=YEARLY");
        assert_eq!(occurrences(&yearly, d(2028, 1, 1), d(2029, 1, 1)).len(), 1);
        // Eine alte tägliche Serie ist auch Jahre später noch da.
        let old = ev(
            d(2012, 1, 1).and_hms_opt(7, 0, 0).unwrap(),
            15,
            "FREQ=DAILY",
        );
        assert_eq!(occurrences(&old, d(2026, 12, 1), d(2026, 12, 8)).len(), 7);
    }

    #[test]
    fn reminders_are_read_written_and_kept() {
        // Lesen: die Viertelstunde aus der Einladung.
        let ev = parse_ics(INVITE).events.remove(0);
        assert_eq!(ev.reminder, Some(15));
        assert_eq!(parse_trigger("-P1D"), Some(1440));
        assert_eq!(parse_trigger("-PT2H"), Some(120));
        assert_eq!(parse_trigger("PT10M"), Some(0));
        assert_eq!(
            (trigger(1440), trigger(120), trigger(45), trigger(0)),
            (
                "-P1D".into(),
                "-PT2H".into(),
                "-PT45M".into(),
                "-PT0M".into()
            )
        );
        // Schreiben und wieder lesen; in einer Antwort an andere steht die eigene Erinnerung nicht.
        let mut own = ev.clone();
        own.reminder = Some(120);
        let text = write_ics(&own, None, 0);
        assert!(text.contains("BEGIN:VALARM\r\nACTION:DISPLAY\r\n"));
        assert_eq!(parse_ics(&text).events[0].reminder, Some(120));
        assert!(!write_ics(&own, Some("REPLY"), 0).contains("VALARM"));

        // Ein Termin vom Server mit zwei Erinnerungen, eine davon per Mail.
        let raw = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:s1\r\nDTSTART:20261202T090000Z\r\nDTEND:20261202T100000Z\r\n\
SUMMARY:Alt\r\nX-FREMD:bleibt\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\nTRIGGER:-PT30M\r\nEND:VALARM\r\n\
BEGIN:VALARM\r\nACTION:EMAIL\r\nTRIGGER:-P1D\r\nEND:VALARM\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        let mut st = Stored {
            ev: parse_ics(raw).events.remove(0),
            raw: raw.into(),
            ..Stored::default()
        };
        assert_eq!(st.ev.reminder, Some(30));
        // Nur der Titel ändert sich: beide Erinnerungen bleiben wörtlich.
        st.ev.title = "Neu".into();
        let kept = ics_for_server(&st, &[], false, 0);
        assert!(kept.contains("SUMMARY:Neu") && kept.contains("X-FREMD:bleibt"));
        assert!(kept.contains("TRIGGER:-PT30M") && kept.contains("ACTION:EMAIL"));
        assert_eq!(kept.matches("BEGIN:VALARM").count(), 2);
        // Die Erinnerung wird geändert: Nur noch die eigene steht drin.
        st.ev.reminder = Some(60);
        let changed = ics_for_server(&st, &[], false, 0);
        assert_eq!(changed.matches("BEGIN:VALARM").count(), 1);
        assert!(changed.contains("TRIGGER:-PT1H") && !changed.contains("ACTION:EMAIL"));
        assert!(changed.contains("X-FREMD:bleibt"));
        assert_eq!(parse_ics(&changed).events[0].reminder, Some(60));
        // Abgeschaltet: keine mehr.
        st.ev.reminder = None;
        assert!(!ics_for_server(&st, &[], false, 0).contains("VALARM"));
    }

    #[test]
    fn due_reminders_show_once_and_can_come_again() {
        let store = Store::open_in_memory().unwrap();
        let mut draft = new_draft(
            &store,
            local_ts(d(2026, 12, 3).and_hms_opt(10, 0, 0).unwrap()),
            Local::now(),
        )
        .unwrap();
        assert_eq!(draft.reminder_minutes, 15);
        draft.title = "Baubesprechung".into();
        let id = save(&store, &draft).unwrap();
        assert_eq!(
            draft_of(&get(&store, id).unwrap(), &Default::default()).reminder_minutes,
            15
        );
        let mut quiet = draft.clone();
        quiet.title = "Ohne Erinnerung".into();
        quiet.reminder_minutes = -1;
        save(&store, &quiet).unwrap();
        // Jeden Tag um 8, eine Stunde vorher erinnern.
        let mut daily = new_draft(
            &store,
            local_ts(d(2026, 12, 1).and_hms_opt(8, 0, 0).unwrap()),
            Local::now(),
        )
        .unwrap();
        daily.title = "Morgenrunde".into();
        daily.repeat = RepeatRule::Daily;
        daily.reminder_minutes = 60;
        let daily_id = save(&store, &daily).unwrap();

        let at = |h, m| d(2026, 12, 3).and_hms_opt(h, m, 0).unwrap();
        let titles = |now| -> Vec<(String, String)> {
            due_reminders(&store, now)
                .unwrap()
                .into_iter()
                .map(|r| (r.title, r.distance))
                .collect()
        };
        assert!(titles(at(6, 59)).is_empty());
        assert_eq!(
            titles(at(7, 0)),
            vec![("Morgenrunde".to_string(), "in 1 Stunde".to_string())]
        );
        assert!(
            titles(at(9, 44)).is_empty(),
            "die Morgenrunde ist vorbei, die Besprechung noch nicht dran"
        );
        assert_eq!(
            titles(at(9, 45)),
            vec![("Baubesprechung".to_string(), "in 15 Minuten".to_string())]
        );
        assert_eq!(titles(at(10, 0))[0].1, "jetzt");
        assert_eq!(titles(at(10, 10))[0].1, "seit 10 Minuten");
        assert!(titles(at(11, 0)).is_empty());

        // Später noch einmal, dann erledigt.
        let r = due_reminders(&store, at(9, 45)).unwrap().remove(0);
        assert_eq!(r.event_id, id);
        reminder_done(&store, r.event_id, r.start, 5, local_ts(at(9, 45))).unwrap();
        assert!(titles(at(9, 49)).is_empty());
        assert_eq!(titles(at(9, 50)).len(), 1);
        reminder_done(&store, r.event_id, r.start, 0, local_ts(at(9, 50))).unwrap();
        assert!(titles(at(9, 55)).is_empty());
        // Der Wecker für Android: immer der nächste Zeitpunkt, der noch kommt.
        let next = |now| next_reminder_at(&store, now).unwrap();
        assert_eq!(next(at(6, 0)), local_ts(at(7, 0)));
        assert_eq!(
            next(at(7, 30)),
            local_ts(d(2026, 12, 4).and_hms_opt(7, 0, 0).unwrap()),
            "Besprechung erledigt"
        );
        // Bei einer Serie zählt jedes Vorkommen für sich.
        let today = due_reminders(&store, at(7, 30)).unwrap().remove(0);
        reminder_done(&store, daily_id, today.start, 0, local_ts(at(7, 30))).unwrap();
        assert!(titles(at(7, 40)).is_empty());
        let tomorrow = d(2026, 12, 4).and_hms_opt(7, 30, 0).unwrap();
        assert_eq!(due_reminders(&store, tomorrow).unwrap().len(), 1);

        let labels: Vec<String> = reminder_choices(45).into_iter().map(|c| c.label).collect();
        assert_eq!(labels[..3], ["Keine", "Zum Beginn", "5 Minuten vorher"]);
        assert!(labels.contains(&"45 Minuten vorher".to_string()));
        assert_eq!(reminder_label(60), "1 Stunde vorher");
        assert_eq!(reminder_label(10_080), "1 Woche vorher");
        assert_eq!(reminder_choices(15).len(), 11);
    }

    #[test]
    fn deleting_asks_per_day_for_series_and_multi_day_events() {
        let store = Store::open_in_memory().unwrap();
        let own = Default::default();
        let at = |day: u32, h: u32| local_ts(d(2026, 12, day).and_hms_opt(h, 0, 0).unwrap());
        let mut series = new_draft(&store, at(1, 9), Local::now()).unwrap();
        series.title = "Montage".into();
        series.repeat = RepeatRule::Daily;
        let id = save(&store, &series).unwrap();
        let mut one = occurrence_draft(&store, id, at(3, 9), &own).unwrap();
        one.start = at(3, 11);
        one.end = at(3, 12);
        let single = save(&store, &one).unwrap();
        let days = series_days(&store, single, d(2026, 12, 1)).unwrap();
        assert_eq!(days.len(), 60);
        assert_eq!((days[0].id, days[0].start), (id, at(1, 9)));
        assert_eq!((days[2].id, days[2].start), (single, at(3, 11)));
        assert_eq!(root_id(&store, single).unwrap(), id);

        // Ganztägig vom 1. bis 3.: drei Tage; der mittlere fällt aus, es bleiben zwei Termine.
        let mut trip = new_draft(&store, at(1, 9), Local::now()).unwrap();
        trip.title = "Messe".into();
        trip.all_day = true;
        trip.end = at(3, 9);
        let tid = save(&store, &trip).unwrap();
        let days = series_days(&store, tid, d(2026, 12, 1)).unwrap();
        assert_eq!(days.len(), 3);
        let rest = drop_days(&store, tid, &[days[1].start], &own).unwrap();
        assert_eq!(rest.len(), 2);
        assert_eq!((rest[0].id, rest[1].id), (tid, 0));
        assert_eq!(local_naive(rest[1].start).date(), d(2026, 12, 3));
    }

    #[test]
    fn single_occurrences_of_a_series_can_be_changed_and_deleted() {
        let store = Store::open_in_memory().unwrap();
        let own = Default::default();
        // Jeden Tag um 9, ab dem 1. Dezember.
        let mut series = new_draft(
            &store,
            local_ts(d(2026, 12, 1).and_hms_opt(9, 0, 0).unwrap()),
            Local::now(),
        )
        .unwrap();
        series.title = "Morgenrunde".into();
        series.repeat = RepeatRule::Daily;
        let id = save(&store, &series).unwrap();
        let at = |day: u32, h: u32| local_ts(d(2026, 12, day).and_hms_opt(h, 0, 0).unwrap());
        let on = |day: u32| -> Vec<(String, String, bool)> {
            let m = month(&store, 2026, 12, d(2026, 12, 1)).unwrap();
            m.days
                .iter()
                .find(|x| x.date_key == format!("2026-12-{day:02}"))
                .unwrap()
                .events
                .iter()
                .map(|e| (e.title.clone(), e.start_label.clone(), e.series))
                .collect()
        };
        assert_eq!(
            on(3),
            vec![("Morgenrunde".to_string(), "09:00".to_string(), true)]
        );

        // Nur der 3. Dezember: zwei Stunden später und anders benannt.
        let mut one = occurrence_draft(&store, id, at(3, 9), &own).unwrap();
        assert_eq!((one.id, one.series_id, one.occurrence), (0, id, at(3, 9)));
        assert_eq!(one.repeat, RepeatRule::None);
        one.title = "Morgenrunde mit Gast".into();
        one.start = at(3, 11);
        one.end = at(3, 12);
        let single = save(&store, &one).unwrap();
        assert_ne!(single, id);
        assert_eq!(
            on(3),
            vec![(
                "Morgenrunde mit Gast".to_string(),
                "11:00".to_string(),
                true
            )]
        );
        assert_eq!(on(2)[0].1, "09:00");
        assert_eq!(on(4)[0].1, "09:00");
        // Das ursprüngliche Vorkommen gibt es nicht mehr.
        assert!(occurrence_draft(&store, id, at(3, 9), &own).is_err());
        // Den Einzeltermin noch einmal ändern: Er bleibt ein Einzeltermin derselben Serie.
        let mut again = single_draft(&store, &get(&store, single).unwrap(), &own).unwrap();
        assert_eq!(
            (again.id, again.series_id, again.occurrence),
            (single, id, at(3, 9))
        );
        again.location = "Werkstatt".into();
        again.all_day = true;
        assert!(
            save(&store, &again).is_err(),
            "Ganztägig geht nur an der Serie"
        );
        again.all_day = false;
        assert_eq!(save(&store, &again).unwrap(), single);
        assert_eq!(get(&store, single).unwrap().ev.location, "Werkstatt");

        // Den 5. Dezember ganz streichen.
        delete_occurrence(&store, id, at(5, 9)).unwrap();
        assert!(on(5).is_empty());
        assert_eq!(on(6).len(), 1);

        // So geht die Serie zum Server: die Serie mit der Auslassung, dazu der Einzeltermin.
        let master = get(&store, id).unwrap();
        let singles = overrides_of(&store, &master).unwrap();
        assert_eq!(singles.len(), 1);
        let text = ics_for_server(&master, &singles, true, 0);
        assert_eq!(text.matches("BEGIN:VEVENT").count(), 2);
        let back = parse_ics(&text);
        assert_eq!(back.events.len(), 2);
        assert_eq!(back.events[0].exdates, vec![at(5, 9)]);
        assert_eq!(back.events[0].uid, back.events[1].uid);
        assert_eq!(back.events[1].recurrence_id, Some(at(3, 9)));
        assert_eq!(back.events[1].title, "Morgenrunde mit Gast");
        assert!(back.events[1].rrule.is_empty());

        // Kommt dieselbe Datei vom Server zurück (mit etwas Fremdem darin), bleibt das Fremde beim Ändern stehen.
        let raw = text.replace(
            "SUMMARY:Morgenrunde mit Gast",
            "SUMMARY:Morgenrunde mit Gast\r\nX-FREMD:bleibt",
        );
        let mut from_server = master.clone();
        from_server.raw = raw;
        let merged = ics_for_server(&from_server, &singles, true, 0);
        assert_eq!(merged.matches("BEGIN:VEVENT").count(), 2);
        assert_eq!(merged.matches("RECURRENCE-ID").count(), 1);
        assert!(merged.contains("X-FREMD:bleibt") && merged.contains("LOCATION:Werkstatt"));
        // Ist der Einzeltermin hier gelöscht, verschwindet er auch dort.
        let without = ics_for_server(&from_server, &[], true, 0);
        assert_eq!(without.matches("BEGIN:VEVENT").count(), 1);
        assert!(without.ends_with("END:VCALENDAR\r\n"));

        // Den Einzeltermin löschen: Der Tag bleibt leer, das alte Vorkommen kommt nicht zurück.
        delete(&store, single).unwrap();
        assert!(on(3).is_empty());
        assert!(get(&store, id).unwrap().ev.exdates.contains(&at(3, 9)));
        // Die Serie löschen nimmt ihre Einzeltermine mit.
        let mut other = occurrence_draft(&store, id, at(8, 9), &own).unwrap();
        other.title = "Einzeln".into();
        let other_id = save(&store, &other).unwrap();
        delete(&store, id).unwrap();
        assert!(get(&store, other_id).is_err());
        assert!(on(8).is_empty() && on(9).is_empty());
    }

    #[test]
    fn search_finds_upcoming_first_and_series_once() {
        let store = Store::open_in_memory().unwrap();
        let cal = local_calendar(&store).unwrap();
        let add = |uid: &str, title: &str, day: u32, place: &str, rrule: &str| {
            let mut e = ev(d(2026, 12, day).and_hms_opt(10, 0, 0).unwrap(), 60, rrule);
            e.uid = uid.into();
            e.title = title.into();
            e.location = place.into();
            put(&store, cal, &e, "", "", "", false).unwrap();
        };
        add("a", "Wartung Brandmeldeanlage", 1, "Rathaus", "");
        add("b", "Wartung Videoanlage", 10, "Autohaus Berger", "");
        add("c", "Team-Runde", 1, "Besprechungsraum", "FREQ=WEEKLY");
        add("d", "Abnahme", 20, "RATHAUS, Technikraum", "");
        let now = d(2026, 12, 3).and_hms_opt(8, 0, 0).unwrap();
        let find = |q: &str| -> Vec<(String, String)> {
            search(&store, q, 50, now)
                .unwrap()
                .into_iter()
                .map(|e| (e.title, date_key(local_naive(e.start).date())))
                .collect()
        };
        // Bevorstehendes zuerst, Vergangenes danach.
        assert_eq!(
            find("wartung"),
            vec![
                ("Wartung Videoanlage".to_string(), "2026-12-10".to_string()),
                (
                    "Wartung Brandmeldeanlage".to_string(),
                    "2026-12-01".to_string()
                ),
            ]
        );
        // Ort zählt mit, Groß- und Kleinschreibung nicht; alle Wörter müssen passen.
        assert_eq!(find("rathaus").len(), 2);
        assert_eq!(find("rathaus technik")[0].0, "Abnahme");
        assert!(find("rathaus berger").is_empty());
        // Die Serie steht einmal da, mit ihrem nächsten Termin (Dienstag, 8. Dezember).
        assert_eq!(
            find("team"),
            vec![("Team-Runde".to_string(), "2026-12-08".to_string())]
        );
        assert!(find("  ").is_empty());
        assert_eq!(search(&store, "a", 2, now).unwrap().len(), 2);
    }

    #[test]
    fn week_view_lays_events_side_by_side() {
        let store = Store::open_in_memory().unwrap();
        let cal = local_calendar(&store).unwrap();
        let add = |uid: &str, day: u32, h: u32, m: u32, minutes: i64| {
            let mut e = ev(d(2026, 12, day).and_hms_opt(h, m, 0).unwrap(), minutes, "");
            e.uid = uid.into();
            e.title = uid.into();
            put(&store, cal, &e, "", "", "", false).unwrap();
        };
        add("lang", 3, 9, 0, 120); // 09:00–11:00
        add("kurz", 3, 9, 30, 30); // 09:30–10:00, neben „lang“
        add("danach", 3, 10, 0, 60); // 10:00–11:00, wieder in der zweiten Spalte
        add("allein", 3, 14, 0, 5); // sehr kurz: bekommt 15 Minuten
        add("nachts", 4, 22, 0, 240); // 22:00 bis 02:00 am Folgetag
        add("früh", 1, 5, 30, 60);
        let free = Ev {
            uid: "frei".into(),
            title: "Betriebsausflug".into(),
            start: midnight(d(2026, 12, 2)).and_utc().timestamp(),
            end: midnight(d(2026, 12, 4)).and_utc().timestamp(),
            all_day: true,
            ..Ev::default()
        };
        put(&store, cal, &free, "", "", "", false).unwrap();

        let now = d(2026, 12, 3).and_hms_opt(8, 15, 0).unwrap();
        let w = week(&store, d(2026, 12, 3), 7, now).unwrap();
        assert_eq!(w.title, "30. Nov. – 6. Dez. 2026");
        assert_eq!(w.week, 49);
        assert_eq!(w.days.len(), 7);
        assert_eq!(w.days[0].date_key, "2026-11-30");
        assert_eq!(w.now_minute, 8 * 60 + 15);
        assert_eq!(local_day(w.prev_start), d(2026, 11, 23));
        assert_eq!(local_day(w.next_start), d(2026, 12, 7));
        assert_eq!((w.first_minute, w.last_minute), (5 * 60, 19 * 60));

        let thu = &w.days[3];
        assert!(thu.today);
        assert_eq!(thu.weekday, "Do");
        let places: Vec<(&str, u32, u32, u32, u32)> = thu
            .timed
            .iter()
            .map(|t| {
                (
                    t.event.title.as_str(),
                    t.start_minute,
                    t.end_minute,
                    t.lane,
                    t.lanes,
                )
            })
            .collect();
        assert_eq!(
            places,
            vec![
                ("lang", 540, 660, 0, 2),
                ("kurz", 570, 600, 1, 2),
                ("danach", 600, 660, 1, 2),
                ("allein", 840, 855, 0, 1),
            ]
        );
        // Ganztägig: Mittwoch und Donnerstag, nicht mehr am Freitag.
        assert_eq!(w.days[2].all_day.len(), 1);
        assert_eq!(thu.all_day[0].title, "Betriebsausflug");
        assert!(w.days[4].all_day.is_empty());
        // Über Mitternacht: am Freitag bis 24 Uhr, am Samstag ab 0 Uhr.
        let fri = &w.days[4].timed[0];
        assert_eq!((fri.start_minute, fri.end_minute), (1320, 1440));
        let sat = &w.days[5].timed[0];
        assert_eq!((sat.start_minute, sat.end_minute), (0, 120));

        // Tagesansicht und Arbeitswoche.
        let day = week(&store, d(2026, 12, 3), 1, now).unwrap();
        assert_eq!(day.title, "Donnerstag, 3. Dezember 2026");
        assert_eq!(day.days.len(), 1);
        assert_eq!(day.days[0].timed.len(), 4);
        assert_eq!(local_day(day.next_start), d(2026, 12, 4));
        let work = week(&store, d(2026, 12, 12), 5, now).unwrap();
        assert_eq!(work.title, "7. – 11. Dezember 2026");
        assert_eq!(work.days.len(), 5);
        assert_eq!((work.first_minute, work.last_minute), (7 * 60, 19 * 60));
    }

    #[test]
    fn month_grid_and_agenda() {
        let store = Store::open_in_memory().unwrap();
        let cal = local_calendar(&store).unwrap();
        let start = d(2026, 12, 2).and_hms_opt(10, 0, 0).unwrap();
        let mut a = ev(start, 90, "");
        a.uid = "a".into();
        a.title = "Besprechung".into();
        put(&store, cal, &a, "", "", "", false).unwrap();
        let free = Ev {
            uid: "b".into(),
            title: "Betriebsferien".into(),
            start: midnight(d(2026, 12, 24)).and_utc().timestamp(),
            end: midnight(d(2027, 1, 2)).and_utc().timestamp(),
            all_day: true,
            ..Ev::default()
        };
        put(&store, cal, &free, "", "", "", false).unwrap();
        let m = month(&store, 2026, 12, d(2026, 12, 2)).unwrap();
        assert_eq!(m.title, "Dezember 2026");
        assert_eq!(m.days.len(), 42);
        assert_eq!(m.days[0].date_key, "2026-11-30");
        assert!(!m.days[0].in_month);
        let second = &m.days[2];
        assert!(second.today);
        assert_eq!(second.events[0].title, "Besprechung");
        assert_eq!(second.events[0].time_label, "10:00–11:30");
        assert_eq!(
            second.events[0].when_label,
            "Mittwoch, 2. Dezember 2026, 10:00–11:30"
        );
        let with_holiday = m.days.iter().filter(|x| !x.events.is_empty()).count();
        assert_eq!(with_holiday, 1 + 9, "der Urlaub steht an jedem seiner Tage");
        assert_eq!((m.next_year, m.next_month), (2027, 1));
        assert_eq!(m.weeks[0], 49);

        let ag = agenda(&store, 30, d(2026, 12, 2)).unwrap();
        assert_eq!(ag[0].title, "Heute");
        assert_eq!(ag[1].title, "Donnerstag, 24. Dezember");
        // Unsichtbare Kalender zählen nicht mit.
        set_visible(&store, cal, false).unwrap();
        assert!(agenda(&store, 30, d(2026, 12, 2)).unwrap().is_empty());
    }

    #[test]
    fn save_edit_and_delete() {
        let store = Store::open_in_memory().unwrap();
        let now = Local::now();
        let mut draft = new_draft(&store, 0, now).unwrap();
        assert!(save(&store, &draft).is_err(), "ohne Titel geht es nicht");
        draft.title = " Zahnarzt ".into();
        draft.repeat = RepeatRule::Yearly;
        let id = save(&store, &draft).unwrap();
        let back = draft_of(&get(&store, id).unwrap(), &Default::default());
        assert_eq!(back.title, "Zahnarzt");
        assert_eq!((back.start, back.end), (draft.start, draft.end));
        assert_eq!(back.repeat, RepeatRule::Yearly);
        // Ganztägig über zwei Tage: Die Oberfläche bekommt den letzten Tag zurück.
        let mut all = back.clone();
        all.all_day = true;
        all.end = all.start + 86_400;
        save(&store, &all).unwrap();
        let st = get(&store, id).unwrap();
        assert_eq!(st.ev.end - st.ev.start, 2 * 86_400);
        assert_eq!(st.ev.sequence, 1);
        let again = draft_of(&st, &Default::default());
        assert_eq!(
            local_naive(again.end).date() - local_naive(again.start).date(),
            Duration::days(1)
        );
        delete(&store, id).unwrap();
        assert!(get(&store, id).is_err());
    }

    #[test]
    fn finds_conflicts() {
        let store = Store::open_in_memory().unwrap();
        let cal = local_calendar(&store).unwrap();
        let mut a = ev(d(2026, 12, 2).and_hms_opt(10, 0, 0).unwrap(), 60, "");
        a.uid = "a".into();
        a.title = "Kundentermin".into();
        put(&store, cal, &a, "", "", "", false).unwrap();
        let mut b = ev(d(2026, 12, 2).and_hms_opt(10, 30, 0).unwrap(), 60, "");
        b.uid = "b".into();
        assert_eq!(
            conflicts(&store, &b).unwrap(),
            vec!["Kundentermin (10:00–11:00)"]
        );
        let mut c = ev(d(2026, 12, 2).and_hms_opt(11, 0, 0).unwrap(), 60, "");
        c.uid = "c".into();
        assert!(
            conflicts(&store, &c).unwrap().is_empty(),
            "direkt danach ist frei"
        );
    }

    #[test]
    fn detects_dates_in_text() {
        let today = d(2026, 12, 1); // Dienstag
        let at = |y, m, day, h, min| d(y, m, day).and_hms_opt(h, min, 0).unwrap();
        let f = detect("Passt Ihnen der 12.12.2026 um 14:30 Uhr?", today).unwrap();
        assert_eq!((f.start, f.all_day), (at(2026, 12, 12, 14, 30), false));
        assert_eq!(f.end, at(2026, 12, 12, 15, 30));
        let f = detect("Wir kommen am 3.2. von 9 Uhr bis 11 Uhr vorbei.", today).unwrap();
        assert_eq!(
            (f.start, f.end),
            (at(2027, 2, 3, 9, 0), at(2027, 2, 3, 11, 0))
        );
        let f = detect("Termin: 15. Januar, 10:00-11:30 bei uns", today).unwrap();
        assert_eq!(
            (f.start, f.end),
            (at(2027, 1, 15, 10, 0), at(2027, 1, 15, 11, 30))
        );
        let f = detect(
            "Guten Morgen, können wir morgen um 8 Uhr telefonieren?",
            today,
        )
        .unwrap();
        assert_eq!(f.start, at(2026, 12, 2, 8, 0));
        let f = detect("Die Abnahme ist am Freitag.", today).unwrap();
        assert_eq!((f.start, f.all_day), (at(2026, 12, 4, 0, 0), true));
        let f = detect("Rechnung vom 03.11.2026, zahlbar bis 17.12.2026", today).unwrap();
        assert_eq!(
            f.start.date(),
            d(2026, 12, 17),
            "Vergangenes wird übersprungen"
        );
        assert!(detect("Version 2.5.1 kostet 14.30 Euro", d(2026, 6, 1)).is_none_or(|f| f.all_day));
        assert!(detect("Vielen Dank und viele Grüße", today).is_none());
    }

    #[test]
    fn appointments_are_found_in_mails_and_nothing_else() {
        let today = d(2026, 12, 1); // Dienstag
        let at = |m, day, h, min| d(2026, m, day).and_hms_opt(h, min, 0).unwrap();
        let ask = |text: &str| suggest("", text, today, today);

        let s = ask("Guten Tag Herr Beispiel,\nhaben Sie am 10.12. um 14 Uhr Zeit?\nViele Grüße")
            .unwrap();
        assert_eq!(
            (s.found.start, s.found.all_day, s.question),
            (at(12, 10, 14, 0), false, true)
        );
        assert_eq!(s.quote, "haben Sie am 10.12. um 14 Uhr Zeit?");
        // Wochentag, Uhrzeit ohne „Uhr“.
        let s = ask("Hätten Sie nächsten Dienstag um 10 Zeit für ein kurzes Gespräch?").unwrap();
        assert_eq!(
            (s.found.start, s.found.end),
            (at(12, 8, 10, 0), at(12, 8, 11, 0))
        );
        // Eine Ankündigung ohne Frage, ohne Uhrzeit.
        let s = ask("Wir kommen am Freitag zur Wartung vorbei.").unwrap();
        assert_eq!(
            (s.found.start, s.found.all_day, s.question),
            (at(12, 4, 0, 0), true, false)
        );
        // Die Uhrzeit steht vor dem Tag.
        let s = ask("Unser Techniker ist um 14 Uhr am Freitag bei Ihnen.").unwrap();
        assert_eq!(s.found.start, at(12, 4, 14, 0));
        // Der Tag in einem Satz, die Uhrzeit im nächsten.
        let s = ask("Hallo Kai,\n\nder 9. Dezember passt uns grundsätzlich. Können eure Techniker schon um 7 Uhr da sein? Dann ist die Halle noch leer.").unwrap();
        assert_eq!(
            (s.found.start, s.found.all_day, s.question),
            (at(12, 9, 7, 0), false, true)
        );
        assert!(s.quote.starts_with("der 9. Dezember") && s.quote.ends_with("da sein?"));
        // Der Betreff zählt mit.
        let s = suggest(
            "Besichtigung am 15.12. um 9 Uhr",
            "Passt das?",
            today,
            today,
        )
        .unwrap();
        assert_eq!(s.found.start, at(12, 15, 9, 0));

        // Kein Termin: Rechnungen, Lieferungen, Rückblicke, bloße Daten, Zitate, Text nach dem Gruß.
        for text in [
            "Rechnung vom 03.11.2026, zahlbar bis 17.12.2026",
            "Ihre Sendung wird morgen zwischen 9 und 13 Uhr zugestellt.",
            "Die Lieferung erfolgt am 12.12.",
            "Wie am Montag besprochen schicke ich Ihnen die Unterlagen.",
            "Vielen Dank für den Termin am Freitag.",
            "Das Angebot gilt bis 31.12.2026.",
            "Um 10 Prozent günstiger wird es am Freitag nicht.",
            "> Haben Sie am 10.12. um 14 Uhr Zeit?",
            "Alles klar.\nViele Grüße\nAnna\nBetriebsferien: Termine wieder ab 4.1.",
            "Alles klar.\n\nAm 27.11.2026 schrieb Kai Muster:\nHaben Sie am 10.12. um 14 Uhr Zeit?",
            "Guten Morgen, die Unterlagen sind da.",
        ] {
            assert_eq!(ask(text), None, "{text}");
        }
        // „morgen“ zählt ab dem Tag der Mail: Eine alte Mail fragt nicht mehr.
        let old = suggest(
            "",
            "Haben Sie morgen um 9 Uhr Zeit?",
            d(2026, 11, 20),
            today,
        );
        assert_eq!(old, None);
        let fresh = suggest(
            "",
            "Haben Sie morgen um 9 Uhr Zeit?",
            d(2026, 11, 30),
            today,
        )
        .unwrap();
        assert_eq!(fresh.found.start, at(12, 1, 9, 0));
    }

    #[test]
    fn a_request_for_a_site_visit_without_date_still_asks() {
        let store = Store::open_in_memory().unwrap();
        // Freitag: der Platzhalter springt über das Wochenende auf Montag.
        let now = Local.with_ymd_and_hms(2026, 12, 4, 12, 0, 0).unwrap();
        let text = "Hallo Herr Heyden,\nwir planen eine Alarmanlage. Können Sie für eine Begehung vorbeikommen?\n\n\
                    Mit freundlichen Grüßen\nPeter Lang\nLang Immobilien GmbH\nHauptstraße 5\n61118 Bad Vilbel\nTel. 06101 123456\n\n\
                    Am 01.12.2026 schrieb Kai:\n> Gerne am 20.12. um 10 Uhr";
        let hint = mail_hint(&store, 11, "Anfrage Alarmanlage", text, "Peter Lang", now.timestamp(), now)
            .unwrap()
            .unwrap();
        assert!(hint.undated);
        assert_eq!(hint.when_label, "Noch kein Datum genannt");
        assert_eq!(hint.quote, "Können Sie für eine Begehung vorbeikommen?");
        assert_eq!(hint.draft.title, "Begehung Lang Immobilien GmbH");
        assert_eq!(hint.draft.location, "Hauptstraße 5, 61118 Bad Vilbel");
        assert!(hint.draft.notes.contains("06101 123456"));
        let start = local_naive(hint.draft.start);
        assert_eq!(start, NaiveDate::from_ymd_opt(2026, 12, 7).unwrap().and_hms_opt(9, 0, 0).unwrap());
        // Ohne Bitte um einen Termin vor Ort und ohne Datum: keine Frage.
        assert!(mail_hint(&store, 12, "Frage", "Wie geht es?", "Peter", now.timestamp(), now)
            .unwrap()
            .is_none());
    }

    #[test]
    fn short_confirmation_asks_for_the_quoted_appointment_unless_it_is_already_there() {
        let store = Store::open_in_memory().unwrap();
        let now = Local.with_ymd_and_hms(2026, 12, 11, 15, 0, 0).unwrap();
        let text = "Ok, Danke Ihnen.\n\nMilan Kulich\n\nVon: Kai\nGesendet: Freitag\nBetreff: Fragen\n\nDann telefonieren wir am Montag, 14.12., um 10 Uhr. Passt Ihnen das?\n";
        let hint = mail_hint(&store, 21, "Re: Fragen", text, "Milan Kulich", now.timestamp(), now)
            .unwrap()
            .expect("bestätigter Termin aus der zitierten Mail");
        assert!(!hint.entered);
        assert_eq!(hint.headline, "Bestätigter Termin, noch nicht im Kalender");
        let start = Local.timestamp_opt(hint.draft.start, 0).unwrap();
        assert_eq!((start.day(), start.hour()), (14, 10));
        // Ohne Zustimmung bleibt eine fremde zitierte Mail stumm.
        let plain = text.replace("Ok, Danke Ihnen.", "Anbei die Unterlagen zur Anlage.");
        assert!(mail_hint(&store, 22, "Re: Fragen", &plain, "Milan Kulich", now.timestamp(), now).unwrap().is_none());
        // Steht er schon drin, wird nicht gefragt.
        save(&store, &hint.draft).unwrap();
        let again = mail_hint(&store, 23, "Re: Fragen", text, "Milan Kulich", now.timestamp(), now).unwrap().unwrap();
        assert!(again.entered);
        assert!(again.headline.starts_with("Steht schon im Kalender"));
    }

    #[test]
    fn outlook_reply_confirms_a_call_from_the_quoted_mail() {
        // Echte Form (Kai 12.12.2026): Outlook-Zitat mit Strichlinie, „Ich rufe Sie am Montag um 10 Uhr an“.
        let store = Store::open_in_memory().unwrap();
        let now = Local.with_ymd_and_hms(2026, 12, 12, 9, 0, 0).unwrap();
        let written = Local.with_ymd_and_hms(2026, 12, 11, 21, 34, 0).unwrap().timestamp();
        let text = "Ok, Danke Ihnen.\r\n\r\n________________________________\r\nFrom: Kai <kai@example.org>\r\nSent: Friday, 11 December 2026 21:09:26\r\nTo: Kunde <kunde@example.org>\r\nSubject: RE: Fragen\r\n\r\nCAUTION: External Sender\r\n\r\nHallo Herr Kunde,\r\n\r\nvielen Dank für Ihre Rückmeldung. Montagvormittag passt gut. Ich rufe Sie am Montag um 10 Uhr an, dann gehen wir alle Punkte in Ruhe durch.\r\n\r\nViele Grüße\r\nKai\r\n\r\nVon: Kunde <kunde@example.org>\r\nGesendet: Freitag, 11. Dezember 2026 um 19:13\r\n\r\nAber besten wäre Montagvormittag zwischen 9:30-11:30.\r\n";
        let hint = mail_hint(&store, 31, "Re: Fragen", text, "Kunde", written, now)
            .unwrap()
            .expect("bestätigter Anruf aus dem Outlook-Zitat");
        assert_eq!(hint.headline, "Bestätigter Termin, noch nicht im Kalender");
        let start = Local.timestamp_opt(hint.draft.start, 0).unwrap();
        assert_eq!((start.day(), start.hour()), (14, 10));
    }

    #[test]
    fn a_mail_asks_whether_its_appointment_should_go_into_the_calendar() {
        let store = Store::open_in_memory().unwrap();
        let now = Local.with_ymd_and_hms(2026, 12, 1, 12, 0, 0).unwrap();
        let written = now.timestamp() - 3600;
        let text = "Guten Tag,\nhaben Sie am 10.12. um 14 Uhr Zeit für die Abnahme?\nViele Grüße";
        let ask = |s: &Store| {
            mail_hint(
                s,
                7,
                "AW: Abnahme Videoanlage",
                text,
                "Anna Schmidt",
                written,
                now,
            )
            .unwrap()
        };
        let hint = ask(&store).unwrap();
        assert_eq!(hint.headline, "Terminanfrage");
        assert_eq!(
            hint.when_label,
            "Donnerstag, 10. Dezember 2026, 14:00–15:00"
        );
        assert_eq!((hint.conflict.as_str(), hint.entered), ("", false));
        assert_eq!(hint.draft.title, "Abnahme Videoanlage");
        assert!(
            hint.draft.notes.contains("haben Sie am 10.12.")
                && hint.draft.notes.ends_with("Aus der Mail von Anna Schmidt")
        );
        assert_eq!(hint.draft.reminder_minutes, DEFAULT_REMINDER as i32);

        // Steht da schon etwas, sagt die Frage es gleich dazu.
        let mut other = new_draft(&store, 0, now).unwrap();
        other.title = "Team-Runde".into();
        other.start = local_ts(d(2026, 12, 10).and_hms_opt(14, 30, 0).unwrap());
        other.end = other.start + 1800;
        let other_id = save(&store, &other).unwrap();
        assert_eq!(
            ask(&store).unwrap().conflict,
            "Überschneidet sich mit Team-Runde (14:30–15:00)"
        );
        delete(&store, other_id).unwrap();

        // Eingetragen: Die Frage zeigt nur noch, wo der Termin steht. Gelöscht: Ruhe.
        let id = save(&store, &hint.draft).unwrap();
        set_hint_state(&store, 7, "entered", id).unwrap();
        let done = ask(&store).unwrap();
        assert_eq!(
            (done.headline.as_str(), done.entered, done.event_id),
            ("Im Kalender eingetragen", true, id)
        );
        assert_eq!(done.when_label, hint.when_label);
        delete(&store, id).unwrap();
        assert_eq!(ask(&store), None);

        // Abgewinkt bleibt abgewinkt, und der Schalter stellt alles ab.
        let again = |s: &Store| mail_hint(s, 8, "", text, "Anna", written, now).unwrap();
        assert_eq!(again(&store).unwrap().draft.title, "Abnahme Anna");
        set_hint_state(&store, 8, "dismissed", 0).unwrap();
        assert_eq!(again(&store), None);
        let third = |s: &Store| mail_hint(s, 9, "", text, "Anna", written, now).unwrap();
        assert!(third(&store).is_some());
        store.set_setting("ui.event_hints", "0").unwrap();
        assert_eq!(third(&store), None);
    }

    #[test]
    fn mail_becomes_a_draft() {
        let store = Store::open_in_memory().unwrap();
        let now = Local.with_ymd_and_hms(2026, 12, 1, 12, 0, 0).unwrap();
        let draft = draft_from_mail(
            &store,
            "AW: WG: Wartung Brandmeldeanlage",
            "Hallo,\nwir kommen am 10.12. um 8 Uhr.\n",
            now,
        )
        .unwrap();
        assert_eq!(draft.title, "Wartung Brandmeldeanlage");
        assert_eq!(
            local_naive(draft.start),
            d(2026, 12, 10).and_hms_opt(8, 0, 0).unwrap()
        );
        assert!(!draft.all_day);
    }

    #[test]
    fn event_title_looks_into_the_mail_when_the_subject_says_nothing() {
        let text = "Guten Tag Herr Beispiel,\n\nja, der 4. Januar ab 10 Uhr passt.\n\n> Wir würden die Wartung der Alarmanlage gern am 4. Januar ab 10 Uhr machen.";
        assert_eq!(event_title("leider...", text, "Erika Muster"), "Wartung Erika Muster");
        assert_eq!(event_title("leider...", "ja, passt.", "Erika Muster"), "Termin mit Erika Muster");
        assert_eq!(event_title("", "Montage am Montag?", ""), "Montage");
        assert_eq!(event_title("Angebot Zutrittskontrolle Bürogebäude", "Rückruf am Montag", "J Weber"),
            "Angebot Zutrittskontrolle Bürogebäude");
    }
}
