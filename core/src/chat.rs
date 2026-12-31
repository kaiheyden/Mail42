//! Mailketten als Chat: Jede Mail der Unterhaltung wird eine Sprechblase, ohne Anrede, Grüße,
//! Signatur und Zitate. Nur Anzeige: Wer antwortet, schickt eine ganz normale Mail mit Anrede,
//! Signatur und zitiertem Verlauf.
//!
//! Die Kette kommt aus den gespeicherten Mails derselben Unterhaltung (Eingang und Gesendet) und,
//! für ältere Teile, aus dem zitierten Verlauf der neuesten Mail.

use crate::clean;

/// Eine Sprechblase, bevor sie für die Oberfläche aufbereitet wird.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Said {
    /// Gespeicherte Mail, 0 = nur aus dem Zitat bekannt.
    pub message_id: i64,
    pub who: String,
    pub mine: bool,
    /// Zeitpunkt (Unix), 0 = unbekannt (Zitat).
    pub at: i64,
    /// Datum aus dem Zitat, z. B. „27.11.2026 um 09:14“.
    pub when: String,
    pub text: String,
}

const OPENERS: &[&str] = &[
    "hallo",
    "hi",
    "hey",
    "moin",
    "servus",
    "guten tag",
    "guten morgen",
    "guten abend",
    "sehr geehrte",
    "sehr geehrter",
    "sehr geehrtes",
    "liebe",
    "lieber",
    "hello",
    "dear",
    "grüß gott",
    "grüezi",
];

const CLOSERS: &[&str] = &[
    "gruß",
    "gruss",
    "grüße",
    "grüsse",
    "viele grüße",
    "viele grüsse",
    "beste grüße",
    "beste grüsse",
    "liebe grüße",
    "liebe grüsse",
    "herzliche grüße",
    "freundliche grüße",
    "freundliche grüsse",
    "mit freundlichen grüßen",
    "mit freundlichen grüssen",
    "mit besten grüßen",
    "schöne grüße",
    "sonnige grüße",
    "danke und gruß",
    "danke und grüße",
    "lg",
    "vg",
    "mfg",
    "bg",
    "best regards",
    "kind regards",
    "regards",
    "best",
    "cheers",
    "ciao",
    "bis dann",
];

/// Klein, Leerraum (auch geschützte Leerzeichen) vereinheitlicht, Umlaute zusammengesetzt.
fn plain(line: &str) -> String {
    line.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase()
        .replace("u\u{308}", "ü")
        .replace("a\u{308}", "ä")
        .replace("o\u{308}", "ö")
}

fn opener(line: &str) -> bool {
    let l = plain(line);
    l.chars().count() <= 60
        && OPENERS.iter().any(|o| {
            l == *o
                || l.strip_prefix(o)
                    .is_some_and(|rest| rest.starts_with([' ', ',', '!']))
        })
        && (l.ends_with(',') || l.ends_with('!') || !l.contains(['.', '?']))
}

fn closer(line: &str) -> bool {
    // Zweisprachig: „Mit freundlichen Grüßen / Kind regards,“ zählt wie der erste Teil.
    let l = plain(line);
    let l = l
        .split(" / ")
        .next()
        .unwrap_or("")
        .trim_end_matches([',', '!', '.', ' '])
        .to_string();
    if l.is_empty() || l.chars().count() > 50 {
        return false;
    }
    CLOSERS.iter().any(|c| {
        l == *c
            || l.strip_prefix(c).is_some_and(|rest| {
                rest.starts_with([' ', ',']) && rest.split_whitespace().count() <= 3
            })
    })
}

/// Nur das Gesagte: ohne Anrede, Gruß, Name, Signatur und Zitate.
pub(crate) fn essence(text: &str) -> String {
    let own = match clean::split(text) {
        Some(c) => c.body,
        None => clean::tidy(&text.replace("\r\n", "\n")),
    };
    let mut lines: Vec<&str> = own.lines().map(str::trim_end).collect();
    // Signatur hinter „-- “ und alles Zitierte weg.
    if let Some(p) = lines.iter().position(|l| *l == "--" || *l == "-- ") {
        lines.truncate(p);
    }
    lines.retain(|l| !l.trim_start().starts_with('>'));
    while lines.first().is_some_and(|l| l.trim().is_empty()) {
        lines.remove(0);
    }
    if lines.first().is_some_and(|l| opener(l)) {
        lines.remove(0);
    }
    // Der Gruß steht in den letzten Zeilen; ab dort ist alles Name und Signatur.
    let filled: Vec<usize> = (0..lines.len())
        .filter(|&i| !lines[i].trim().is_empty())
        .collect();
    let from = filled.len().saturating_sub(10);
    if let Some(&g) = filled[from..].iter().rev().find(|&&i| closer(lines[i])) {
        if g > 0 {
            lines.truncate(g);
        }
    }
    let mut out = lines.join("\n");
    while out.contains("\n\n\n") {
        out = out.replace("\n\n\n", "\n\n");
    }
    out.trim().to_string()
}

/// Buchstaben und Ziffern, klein: zum Vergleichen, ob ein Zitat schon als Mail da ist.
fn norm(text: &str) -> String {
    text.chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(char::to_lowercase)
        .collect()
}

/// Name aus „Kai Muster <kai@x.de>“ oder der Teil vor dem @.
pub(crate) fn short_name(who: &str) -> String {
    let w = who.trim();
    let name = match w.rfind('<') {
        Some(lt) if lt > 0 => w[..lt].trim().trim_matches('"').trim(),
        _ => w,
    };
    let name = name.trim_matches(['<', '>']).trim();
    if name.contains('@') && !name.contains(' ') {
        name.split('@').next().unwrap_or(name).to_string()
    } else {
        name.to_string()
    }
}

/// Setzt die Blasen zusammen: erst ältere Teile aus dem Zitat, die nicht als Mail da sind, dann die
/// gespeicherten Mails nach Datum. `quoted` ist der Verlauf der neuesten Mail (neueste zuerst).
pub(crate) fn assemble(
    mut stored: Vec<Said>,
    quoted: Vec<clean::Earlier>,
    is_me: impl Fn(&str) -> bool,
) -> Vec<Said> {
    stored.sort_by_key(|s| s.at);
    let known: Vec<String> = stored.iter().map(|s| norm(&s.text)).collect();
    let mut older: Vec<Said> = vec![];
    for e in quoted.into_iter().rev() {
        let text = essence(&e.body);
        let n = norm(&text);
        if n.is_empty() {
            continue;
        }
        let probe: String = n.chars().take(60).collect();
        let dup = known.iter().any(|k| {
            !k.is_empty()
                && (k.contains(&probe) || n.contains(&k.chars().take(60).collect::<String>()))
        });
        if dup {
            continue;
        }
        older.push(Said {
            message_id: 0,
            mine: is_me(&e.who),
            who: short_name(&e.who),
            at: 0,
            when: e.when.clone(),
            text,
        });
    }
    older.extend(stored.into_iter().filter(|s| !s.text.is_empty()));
    older
}

/// Anrede für die Antwort: wie man selbst zuletzt in der Kette angefangen hat, sonst passend zum
/// Ton der anderen („Sehr geehrte …“ wird „Guten Tag,“), sonst „Hallo Vorname,“.
pub(crate) fn salutation(
    own_openers: &[String],
    their_opener: Option<&str>,
    their_name: &str,
) -> String {
    if let Some(o) = own_openers.iter().rev().find(|o| opener(o)) {
        return o.trim().to_string();
    }
    let formal = their_opener.is_some_and(|o| o.trim().to_lowercase().starts_with("sehr geehrt"));
    let first = their_name
        .split_whitespace()
        .next()
        .unwrap_or("")
        .trim_matches(',');
    if formal || first.is_empty() || first.contains('@') {
        "Guten Tag,".into()
    } else {
        format!("Hallo {first},")
    }
}

/// Die erste Zeile einer Mail, wenn sie eine Anrede ist.
pub(crate) fn first_line_opener(text: &str) -> Option<String> {
    text.lines()
        .map(str::trim)
        .find(|l| !l.is_empty())
        .filter(|l| opener(l))
        .map(str::to_string)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_what_was_said_remains() {
        let t = "Hallo Kai,\n\nder Dienstag passt. Um 7 Uhr?\n\nBeste Grüße\nMarkus Becker\nLeiter Haustechnik\nTelefon 0000\n\nAm 27.11.2026 um 09:14 schrieb Kai <k@x.de>:\n> Hallo Markus,\n> alt";
        assert_eq!(essence(t), "der Dienstag passt. Um 7 Uhr?");
        assert_eq!(
            essence("Hallo Markus,\nwir würden gern im Dezember.\nGruß Kai"),
            "wir würden gern im Dezember."
        );
        assert_eq!(essence("Sehr geehrte Damen und Herren,\n\nanbei die Rechnung.\n\nMit freundlichen Grüßen\n\nA. B."), "anbei die Rechnung.");
        assert_eq!(essence("Danke, passt!"), "Danke, passt!");
        assert_eq!(
            essence("Hallo,\n\nWare kommt morgen.\n\nMit freundlichen Grüßen / Kind regards,\n\nMaria Moros\n\n<tel:0049211> +49 211"),
            "Ware kommt morgen."
        );
        assert_eq!(
            essence("anbei zur Info.\n\nBeste\u{a0}Gru\u{308}ße\n\nMatthias"),
            "anbei zur Info."
        );
    }

    #[test]
    fn quotes_already_stored_are_not_doubled() {
        let stored = vec![Said {
            message_id: 7,
            who: "Kai".into(),
            mine: true,
            at: 100,
            when: String::new(),
            text: "wir würden die jährliche Wartung gern im Dezember machen.".into(),
        }];
        let quoted = vec![
            clean::Earlier { who: "Kai <k@x.de>".into(), when: "27.11.2026".into(), body: "Hallo Markus,\n\nwir würden die jährliche Wartung gern im Dezember machen. Passt euch Dienstag?\n\nViele Grüße\nKai".into() },
            clean::Earlier { who: "Markus Becker".into(), when: "25.11.2026".into(), body: "Hallo Kai,\nwann ist die Wartung?\nGruß\nMarkus".into() },
        ];
        let all = assemble(stored, quoted, |w| w.contains("k@x.de"));
        assert_eq!(all.len(), 2);
        assert_eq!(all[0].who, "Markus Becker");
        assert_eq!(all[0].text, "wann ist die Wartung?");
        assert!(all[1].mine);
    }

    #[test]
    fn reply_starts_like_you_did() {
        assert_eq!(
            salutation(
                &["Hallo Markus,".into()],
                Some("Hallo Kai,"),
                "Markus Becker"
            ),
            "Hallo Markus,"
        );
        assert_eq!(
            salutation(&[], Some("Sehr geehrter Herr Muster,"), "Eva Schulz"),
            "Guten Tag,"
        );
        assert_eq!(salutation(&[], None, "Markus Becker"), "Hallo Markus,");
    }
}
