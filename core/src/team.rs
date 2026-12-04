//! Gemeinsame Postfächer: Bearbeitungsstand und „in Bearbeitung von …“.
//!
//! Beides liegt als IMAP-Schlüsselwort an der Mail auf dem Server, damit alle Kolleginnen und
//! Kollegen dasselbe sehen, auch ohne eigenen Dienst:
//! - `m42.stand.inarbeit` oder `m42.stand.erledigt` (fehlt beides, ist die Mail offen)
//! - `m42.von.<Name>` für die Person, die sie bearbeitet
//!
//! Kategorien sind ebenfalls Schlüsselwörter. Weil ein Schlüsselwort keine Leerzeichen und
//! keine Umlaute enthalten darf, werden Namen hier hin- und zurückübersetzt.

use crate::model::WorkState;

const PREFIX: &str = "m42.";
const STATE_PREFIX: &str = "m42.stand.";
const WHO_PREFIX: &str = "m42.von.";
/// Angeheftet: bleibt oben in der Liste, auf allen Geräten (liegt als Schlüsselwort am Server).
pub(crate) const PIN: &str = "m42.angeheftet";

pub(crate) fn is_pinned(keywords: &str) -> bool {
    keywords.split('\n').any(|k| k.eq_ignore_ascii_case(PIN))
}

/// Schlüsselwörter für Stand und Bearbeiter (nicht das Anheften).
pub(crate) fn is_team_atom(keyword: &str) -> bool {
    let lower = keyword.to_ascii_lowercase();
    lower.starts_with(STATE_PREFIX) || lower.starts_with(WHO_PREFIX)
}

/// Schlüsselwörter, die Mail42 selbst verwaltet und nicht als Kategorie zeigt.
pub(crate) fn is_internal(keyword: &str) -> bool {
    keyword
        .get(..PREFIX.len())
        .is_some_and(|p| p.eq_ignore_ascii_case(PREFIX))
}

/// Ein Name als IMAP-Schlüsselwort: Leerzeichen werden `_`, alles außer Buchstaben, Ziffern,
/// `-` und `.` wird als `=XX` geschrieben.
pub(crate) fn encode(name: &str) -> String {
    let mut out = String::new();
    for b in name.trim().bytes() {
        match b {
            b'a'..=b'z' | b'A'..=b'Z' | b'0'..=b'9' | b'-' | b'.' => out.push(b as char),
            b' ' => out.push('_'),
            _ => out.push_str(&format!("={b:02X}")),
        }
    }
    out
}

/// Umkehrung von [`encode`]. Fremde Schlüsselwörter ohne `=XX` bleiben bis auf `_` unverändert.
pub(crate) fn decode(keyword: &str) -> String {
    let bytes = keyword.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'_' => out.push(b' '),
            b'=' if i + 2 < bytes.len() => {
                let hex = std::str::from_utf8(&bytes[i + 1..i + 3])
                    .ok()
                    .filter(|h| h.bytes().all(|c| c.is_ascii_hexdigit()))
                    .and_then(|h| u8::from_str_radix(h, 16).ok());
                match hex {
                    Some(b) => {
                        out.push(b);
                        i += 2;
                    }
                    None => out.push(b'='),
                }
            }
            b => out.push(b),
        }
        i += 1;
    }
    String::from_utf8(out).unwrap_or_else(|_| keyword.to_string())
}

/// Alle Schreibweisen, unter denen eine Kategorie auf dem Server liegen kann (zum Entfernen).
pub(crate) fn category_atoms(name: &str) -> Vec<String> {
    let mut out = vec![encode(name)];
    let label = match name {
        "Wichtig" => Some("$label1"),
        "Arbeit" => Some("$label2"),
        "Privat" => Some("$label3"),
        "To-do" => Some("$label4"),
        "Später" => Some("$label5"),
        _ => None,
    };
    if let Some(l) = label {
        out.push(l.to_string());
    }
    out
}

pub(crate) fn state_atom(state: WorkState) -> Option<&'static str> {
    match state {
        WorkState::Open => None,
        WorkState::InProgress => Some("m42.stand.inarbeit"),
        WorkState::Done => Some("m42.stand.erledigt"),
    }
}

pub(crate) fn who_atom(name: &str) -> String {
    format!("{WHO_PREFIX}{}", encode(name))
}

/// Stand und Bearbeiter aus den gespeicherten Schlüsselwörtern (eins pro Zeile).
pub(crate) fn read(keywords: &str) -> (WorkState, String) {
    let mut state = WorkState::Open;
    let mut who = String::new();
    for k in keywords.split('\n') {
        let lower = k.to_ascii_lowercase();
        if let Some(rest) = lower.strip_prefix(STATE_PREFIX) {
            match rest {
                "erledigt" => state = WorkState::Done,
                "inarbeit" if state != WorkState::Done => state = WorkState::InProgress,
                _ => {}
            }
        } else if lower.starts_with(WHO_PREFIX) {
            who = decode(&k[WHO_PREFIX.len()..]);
        }
    }
    (state, who)
}

/// Stand und Bearbeiter einer Mail, so wie sie gespeichert sind.
pub(crate) fn team_atoms(keywords: &str) -> Vec<String> {
    keywords
        .split('\n')
        .filter(|k| is_team_atom(k))
        .map(str::to_string)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_survive_the_trip_through_a_keyword() {
        for name in [
            "Simone",
            "Kai Heyden",
            "Büro Süd",
            "A&B (neu)",
            "100%",
            "x=y",
        ] {
            let atom = encode(name);
            assert!(
                atom.bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"-._=".contains(&b)),
                "{atom}"
            );
            assert_eq!(decode(&atom), name);
        }
        assert_eq!(encode("To do"), "To_do");
        assert_eq!(decode("Kunde"), "Kunde");
        assert_eq!(decode("a=b"), "a=b");
        assert_eq!(decode("="), "=");
    }

    #[test]
    fn state_and_handler_are_read_from_keywords() {
        assert_eq!(read("Kunde"), (WorkState::Open, String::new()));
        assert_eq!(
            read("Kunde\nm42.stand.inarbeit\nm42.von.Simone_M=C3=BCller"),
            (WorkState::InProgress, "Simone Müller".to_string())
        );
        // Manche Server schreiben Schlüsselwörter klein oder groß zurück.
        assert_eq!(read("M42.Stand.Erledigt").0, WorkState::Done);
        // „Erledigt“ gewinnt, falls zwei Geräte gleichzeitig geändert haben.
        assert_eq!(
            read("m42.stand.erledigt\nm42.stand.inarbeit").0,
            WorkState::Done
        );
        assert!(is_internal("m42.von.Kai") && !is_internal("Kunde") && !is_internal("m4"));
        assert_eq!(category_atoms("Wichtig"), vec!["Wichtig", "$label1"]);
    }
}
