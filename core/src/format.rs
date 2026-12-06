//! Deutsche Datums- und Größenangaben, für alle Plattformen gleich.

use chrono::{DateTime, Datelike, Local, TimeZone, Timelike};

const WEEKDAYS: [&str; 7] = [
    "Montag",
    "Dienstag",
    "Mittwoch",
    "Donnerstag",
    "Freitag",
    "Samstag",
    "Sonntag",
];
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

fn local(ts: i64) -> DateTime<Local> {
    Local
        .timestamp_opt(ts, 0)
        .single()
        .unwrap_or_else(Local::now)
}

const SHORT_WEEKDAYS: [&str; 7] = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"];

/// Datum in der Nachrichtenliste: „14:32“, „Gestern“, „Mo“, „28.11.26“ (kurz wie im Leitstand).
pub(crate) fn list_date(ts: i64, now: DateTime<Local>) -> String {
    let d = local(ts);
    let days = (now.date_naive() - d.date_naive()).num_days();
    match days {
        i64::MIN..=0 => format!("{:02}:{:02}", d.hour(), d.minute()),
        1 => "Gestern".into(),
        2..=6 => SHORT_WEEKDAYS[d.weekday().num_days_from_monday() as usize].into(),
        _ => format!("{:02}.{:02}.{:02}", d.day(), d.month(), d.year() % 100),
    }
}

/// Sammeladressen und nichtssagende Namen.
pub(crate) const GENERIC: [&str; 24] = [
    "info",
    "noreply",
    "no-reply",
    "no_reply",
    "donotreply",
    "do-not-reply",
    "service",
    "newsletter",
    "news",
    "kontakt",
    "contact",
    "mail",
    "office",
    "support",
    "hello",
    "hallo",
    "team",
    "post",
    "notification",
    "notifications",
    "mailer",
    "bounce",
    "rechnung",
    "kundenservice",
];

/// Anzeigename, der nichts sagt („noreply“, „info“, „Newsletter“): dann lieber aus der Adresse ableiten.
pub(crate) fn is_generic_name(name: &str) -> bool {
    let n: String = name.trim().to_lowercase().chars().filter(|c| !c.is_whitespace()).collect();
    GENERIC.contains(&n.as_str())
}

/// Ein lesbarer Name, wenn eine Mail nur die Adresse mitbringt: „hans-peter.schwemler@…“ wird zu
/// „Hans-Peter Schwemler“. Sammeladressen (info@, noreply@ …) zeigen stattdessen die Firma.
pub(crate) fn name_from_email(email: &str) -> String {
    let email = email.trim();
    let Some((local, _)) = email.split_once('@') else {
        return email.to_string();
    };
    let local = local.split('+').next().unwrap_or(local).to_lowercase();

    let digits = local.chars().filter(|c| c.is_ascii_digit()).count();
    if GENERIC.contains(&local.as_str()) || local.len() < 2 || digits * 2 > local.len() {
        return provider_label(email);
    }
    let words: Vec<String> = local
        .split(['.', '_'])
        .filter(|w| !w.is_empty())
        .map(|w| {
            w.split('-')
                .map(|part| {
                    let mut c = part.chars();
                    match c.next() {
                        Some(f) => f.to_uppercase().collect::<String>() + c.as_str(),
                        None => String::new(),
                    }
                })
                .collect::<Vec<_>>()
                .join("-")
        })
        .collect();
    if words.is_empty() {
        return email.to_string();
    }
    words.join(" ")
}

/// Datum im Lesebereich: „Montag, 30. November 2026 um 14:32“.
pub(crate) fn long_date(ts: i64) -> String {
    let d = local(ts);
    format!(
        "{}, {}. {} {} um {:02}:{:02}",
        WEEKDAYS[d.weekday().num_days_from_monday() as usize],
        d.day(),
        MONTHS[d.month0() as usize],
        d.year(),
        d.hour(),
        d.minute()
    )
}

/// Datumstrenner im Chat: „Heute“, „Gestern“, „Montag, 30. November“ (älter als ein Jahr mit Jahr).
pub(crate) fn chat_day(ts: i64, now: DateTime<Local>) -> String {
    let d = local(ts);
    let days = (now.date_naive() - d.date_naive()).num_days();
    match days {
        i64::MIN..=0 => "Heute".into(),
        1 => "Gestern".into(),
        _ if d.year() == now.year() => format!(
            "{}, {}. {}",
            WEEKDAYS[d.weekday().num_days_from_monday() as usize],
            d.day(),
            MONTHS[d.month0() as usize]
        ),
        _ => format!("{}. {} {}", d.day(), MONTHS[d.month0() as usize], d.year()),
    }
}

/// Uhrzeit: „14:32“.
pub(crate) fn clock(ts: i64) -> String {
    let d = local(ts);
    format!("{:02}:{:02}", d.hour(), d.minute())
}

/// Zwischenüberschrift in der Liste: „Heute“, „Gestern“, „Diese Woche“, „Früher“.
pub(crate) fn date_group(ts: i64, now: DateTime<Local>) -> String {
    let day = Local
        .timestamp_opt(ts, 0)
        .single()
        .unwrap_or(now)
        .date_naive();
    let days = (now.date_naive() - day).num_days();
    match days {
        i64::MIN..=0 => "Heute",
        1 => "Gestern",
        2..=6 => "Diese Woche",
        _ => "Früher",
    }
    .into()
}

/// Datum über dem Homescreen: „Montag, 30. November“.
pub(crate) fn home_date(now: DateTime<Local>) -> String {
    format!(
        "{}, {}. {}",
        WEEKDAYS[now.weekday().num_days_from_monday() as usize],
        now.day(),
        MONTHS[now.month0() as usize]
    )
}

pub(crate) fn greeting(now: DateTime<Local>) -> String {
    match now.hour() {
        5..=10 => "Guten Morgen",
        11..=17 => "Guten Tag",
        _ => "Guten Abend",
    }
    .into()
}

/// „vor 3 Minuten“ – für den letzten Abgleich.
pub(crate) fn relative(ts: i64, now: DateTime<Local>) -> String {
    if ts <= 0 {
        return String::new();
    }
    let secs = (now.timestamp() - ts).max(0);
    match secs {
        0..=59 => "gerade eben".into(),
        60..=119 => "vor 1 Minute".into(),
        120..=3599 => format!("vor {} Minuten", secs / 60),
        3600..=7199 => "vor 1 Stunde".into(),
        7200..=86_399 => format!("vor {} Stunden", secs / 3600),
        _ => list_date(ts, now),
    }
}

/// Name des Anbieters aus der Mailadresse: „Google“ für Gmail, sonst der Firmenname aus der Domain.
pub(crate) fn provider_label(email: &str) -> String {
    let domain = email.rsplit('@').next().unwrap_or("").trim().to_lowercase();
    let known = [
        ("gmail.", "Google"),
        ("googlemail.", "Google"),
        ("outlook.", "Outlook"),
        ("hotmail.", "Outlook"),
        ("live.", "Outlook"),
        ("msn.", "Outlook"),
        ("icloud.", "iCloud"),
        ("me.com", "iCloud"),
        ("mac.com", "iCloud"),
        ("gmx.", "GMX"),
        ("web.de", "WEB.DE"),
        ("t-online.", "Telekom"),
        ("magenta.", "Telekom"),
        ("yahoo.", "Yahoo"),
        ("posteo.", "Posteo"),
        ("mailbox.org", "mailbox.org"),
        ("freenet.", "freenet"),
        ("proton.", "Proton"),
        ("protonmail.", "Proton"),
    ];
    if let Some((_, name)) = known.iter().find(|(start, _)| domain.starts_with(start)) {
        return name.to_string();
    }
    // Eigene Domain: „sicherheitstechnik-klug.de“ wird zu „Sicherheitstechnik Klug“.
    let parts: Vec<&str> = domain.split('.').filter(|p| !p.is_empty()).collect();
    let company = match parts.len() {
        0 => return "Konto".into(),
        1 => parts[0],
        n if n >= 3 && parts[n - 2].len() <= 3 && parts[n - 1].len() <= 2 => parts[n - 3], // firma.co.uk
        n => parts[n - 2],
    };
    company
        .split(['-', '_'])
        .filter(|w| !w.is_empty())
        .map(|w| {
            let mut c = w.chars();
            match c.next() {
                Some(f) => f.to_uppercase().collect::<String>() + c.as_str(),
                None => String::new(),
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

pub(crate) fn size(bytes: u64) -> String {
    if bytes < 1024 {
        format!("{bytes} B")
    } else if bytes < 1024 * 1024 {
        format!("{} KB", (bytes + 512) / 1024)
    } else {
        format!("{:.1} MB", bytes as f64 / (1024.0 * 1024.0)).replace('.', ",")
    }
}

/// Initialen für den Absender-Kreis: „Anna Schmidt“ → „AS“, „info@x.de“ → „I“.
pub(crate) fn initials(name: &str) -> String {
    let words: Vec<&str> = name
        .split(|c: char| c.is_whitespace() || c == '@' || c == '.' || c == ',')
        .filter(|w| {
            w.chars()
                .next()
                .map(|c| c.is_alphanumeric())
                .unwrap_or(false)
        })
        .collect();
    let mut out = String::new();
    if let Some(first) = words.first() {
        out.extend(
            first
                .chars()
                .next()
                .map(|c| c.to_uppercase())
                .into_iter()
                .flatten(),
        );
    }
    if words.len() > 1 && !name.contains('@') {
        if let Some(last) = words.last() {
            out.extend(
                last.chars()
                    .next()
                    .map(|c| c.to_uppercase())
                    .into_iter()
                    .flatten(),
            );
        }
    }
    if out.is_empty() {
        out.push('?');
    }
    out
}

/// Stabile Farbe pro Absender.
pub(crate) fn avatar_color(key: &str) -> String {
    let mut h: u32 = 2166136261;
    for b in key.to_lowercase().bytes() {
        h ^= b as u32;
        h = h.wrapping_mul(16777619);
    }
    crate::theme::AVATAR_COLORS[(h as usize) % crate::theme::AVATAR_COLORS.len()].to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn list_dates() {
        let now = Local.with_ymd_and_hms(2026, 11, 30, 15, 0, 0).unwrap();
        let today = Local
            .with_ymd_and_hms(2026, 11, 30, 9, 5, 0)
            .unwrap()
            .timestamp();
        let yesterday = Local
            .with_ymd_and_hms(2026, 11, 29, 22, 0, 0)
            .unwrap()
            .timestamp();
        let thursday = Local
            .with_ymd_and_hms(2026, 11, 26, 8, 0, 0)
            .unwrap()
            .timestamp();
        let old = Local
            .with_ymd_and_hms(2026, 10, 3, 8, 0, 0)
            .unwrap()
            .timestamp();
        assert_eq!(list_date(today, now), "09:05");
        assert_eq!(list_date(yesterday, now), "Gestern");
        assert_eq!(list_date(thursday, now), "Do");
        assert_eq!(list_date(old, now), "03.10.26");
    }

    #[test]
    fn names_from_addresses() {
        assert_eq!(
            name_from_email("hans-peter.schwemler@firma.de"),
            "Hans-Peter Schwemler"
        );
        assert_eq!(name_from_email("anna_berg+shop@example.com"), "Anna Berg");
        assert_eq!(
            name_from_email("info@sicherheitstechnik-klug.de"),
            "Sicherheitstechnik Klug"
        );
        assert_eq!(name_from_email("noreply@paypal.de"), "Paypal");
    }

    #[test]
    fn initials_work() {
        assert_eq!(initials("Anna Schmidt"), "AS");
        assert_eq!(initials("Schmidt, Anna"), "SA");
        assert_eq!(initials("info@klug.de"), "I");
        assert_eq!(initials(""), "?");
    }

    #[test]
    fn provider_names() {
        assert_eq!(provider_label("kai@googlemail.com"), "Google");
        assert_eq!(provider_label("kai@gmail.com"), "Google");
        assert_eq!(
            provider_label("k@sicherheitstechnik-klug.de"),
            "Sicherheitstechnik Klug"
        );
        assert_eq!(provider_label("k@mail.firma.co.uk"), "Firma");
        assert_eq!(provider_label("k@web.de"), "WEB.DE");
        assert_eq!(provider_label("unsinn"), "Unsinn");
    }

    #[test]
    fn sizes() {
        assert_eq!(size(500), "500 B");
        assert_eq!(size(2048), "2 KB");
        assert_eq!(size(1_572_864), "1,5 MB");
    }
}
