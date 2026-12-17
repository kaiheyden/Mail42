//! Suche mit Filtern. Neben freiem Text versteht das Suchfeld kurze Zusätze:
//!
//! - `von:anna` oder `von:"Anna Schmidt"`: nur Mails dieses Absenders (Name oder Adresse)
//! - `hat:anhang`: nur Mails mit Anhang
//! - `ist:ungelesen`: nur ungelesene
//! - `seit:heute`, `seit:7` (Tage), `seit:jahr`: nur Mails ab diesem Zeitpunkt
//! - `konto:3`: nur dieses Konto (Kennung aus der Kontenliste)
//!
//! Die Oberflächen setzen diese Zusätze über Knöpfe; wer mag, tippt sie selbst.

use chrono::{DateTime, Datelike, Duration, Local, LocalResult, NaiveDate, TimeZone};

#[derive(Debug, Default, PartialEq, Eq)]
pub(crate) struct Query {
    /// Freier Text: Betreff, Absender oder Vorschau enthalten ihn.
    pub text: String,
    pub from: Vec<String>,
    pub attachment: bool,
    pub unread: bool,
    /// Unix-Sekunden.
    pub since: Option<i64>,
    pub account: Option<i64>,
}

fn midnight(date: NaiveDate) -> i64 {
    let naive = date.and_hms_opt(0, 0, 0).expect("Mitternacht");
    match Local.from_local_datetime(&naive) {
        LocalResult::Single(t) | LocalResult::Ambiguous(t, _) => t.timestamp(),
        LocalResult::None => naive.and_utc().timestamp(),
    }
}

/// Zerlegt die Eingabe in Wörter; Anführungszeichen halten mehrere Wörter zusammen.
fn tokens(input: &str) -> Vec<String> {
    let mut out = vec![];
    let mut current = String::new();
    let mut quoted = false;
    for c in input.chars() {
        match c {
            '"' | '„' | '“' | '”' => quoted = !quoted,
            c if c.is_whitespace() && !quoted => {
                if !current.is_empty() {
                    out.push(std::mem::take(&mut current));
                }
            }
            c => current.push(c),
        }
    }
    if !current.is_empty() {
        out.push(current);
    }
    out
}

pub(crate) fn parse(input: &str, now: DateTime<Local>) -> Query {
    let mut q = Query::default();
    let mut text: Vec<String> = vec![];
    let today = now.date_naive();
    for token in tokens(input) {
        let Some((key, value)) = token.split_once(':') else {
            text.push(token);
            continue;
        };
        let value = value.trim();
        let low = value.to_lowercase();
        match key.to_lowercase().as_str() {
            "von" | "from" if !value.is_empty() => q.from.push(value.to_string()),
            "hat" | "has" if matches!(low.as_str(), "anhang" | "anhänge" | "attachment") => {
                q.attachment = true
            }
            "ist" | "is" if matches!(low.as_str(), "ungelesen" | "unread") => q.unread = true,
            "seit" | "since" => {
                let since = match low.as_str() {
                    "heute" => Some(midnight(today)),
                    "gestern" => Some(midnight(today - Duration::days(1))),
                    "woche" => Some(midnight(today - Duration::days(7))),
                    "monat" => Some(midnight(today - Duration::days(30))),
                    "jahr" => NaiveDate::from_ymd_opt(today.year(), 1, 1).map(midnight),
                    other => other
                        .parse::<i64>()
                        .ok()
                        .filter(|d| (0..=36_500).contains(d))
                        .map(|d| midnight(today - Duration::days(d))),
                };
                match since {
                    Some(ts) => q.since = Some(ts),
                    None => text.push(token),
                }
            }
            "konto" | "account" => match value.parse::<i64>() {
                Ok(id) => q.account = Some(id),
                Err(_) => text.push(token),
            },
            // Kein Zusatz, den wir kennen: gehört zum Suchtext („Re: Angebot“, „10:30“).
            _ => text.push(token),
        }
    }
    q.text = text.join(" ");
    q
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plain_text_stays_text() {
        let now = Local::now();
        assert_eq!(parse("Angebot Kita", now).text, "Angebot Kita");
        // Doppelpunkte ohne bekannten Zusatz gehören zum Text.
        assert_eq!(parse("Re: Angebot 10:30", now).text, "Re: Angebot 10:30");
        assert_eq!(parse("  ", now), Query::default());
    }

    #[test]
    fn filters_are_recognised() {
        let now = Local.with_ymd_and_hms(2026, 12, 1, 15, 0, 0).unwrap();
        let q = parse(
            "Rechnung von:\"Elektro Großhandel\" hat:anhang seit:7 konto:3 ist:ungelesen",
            now,
        );
        assert_eq!(q.text, "Rechnung");
        assert_eq!(q.from, vec!["Elektro Großhandel".to_string()]);
        assert!(q.attachment && q.unread);
        assert_eq!(q.account, Some(3));
        let week = Local
            .with_ymd_and_hms(2026, 11, 24, 0, 0, 0)
            .unwrap()
            .timestamp();
        assert_eq!(q.since, Some(week));
        let year = Local
            .with_ymd_and_hms(2026, 1, 1, 0, 0, 0)
            .unwrap()
            .timestamp();
        assert_eq!(parse("seit:jahr", now).since, Some(year));
        let today = Local
            .with_ymd_and_hms(2026, 12, 1, 0, 0, 0)
            .unwrap()
            .timestamp();
        assert_eq!(parse("seit:heute", now).since, Some(today));
        // Unsinn bleibt Text und wirft nichts um.
        let odd = parse("seit:irgendwann konto:x von:", now);
        assert_eq!(odd.since, None);
        assert_eq!(odd.text, "seit:irgendwann konto:x von:");
    }
}
