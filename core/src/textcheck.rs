//! Rechtschreibung und Zeichensetzung prüfen (Kai 14.12.2026), mit dem Knopf beim Schreiben.
//!
//! Ohne KI helfen feste Regeln: doppelte Leerzeichen, Leerzeichen vor Satzzeichen, fehlende nach Komma
//! und Punkt, doppelte Wörter, Satzanfang klein und eine kleine Liste häufiger Tippfehler. Mit KI prüft
//! das Sprachmodell den ganzen Text auf Rechtschreibung, Kommas und Grammatik. Jede Korrektur kommt als
//! „von → zu“ mit kurzem Grund zurück, damit man sie einzeln übernehmen kann. Zitate darunter bleiben außen vor.

/// Eine Korrektur: `from` steht genau so im Text, `to` ersetzt es.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TextFix {
    pub from: String,
    pub to: String,
    pub why: String,
}

/// Ergebnis der Prüfung.
#[derive(Debug, Clone, uniffi::Record)]
pub struct TextCheck {
    pub fixes: Vec<TextFix>,
    /// Kurzer Hinweis, z. B. „Ohne KI: nur einfache Regeln geprüft.“
    pub note: String,
    /// Ob eine KI mitgeprüft hat.
    pub ai: bool,
}

/// Nur der eigene Text: bis zur ersten Zitatzeile („>“, „Am … schrieb“, „-----Ursprüngliche Nachricht“).
pub fn own_part(text: &str) -> &str {
    let mut end = text.len();
    let mut pos = 0;
    for line in text.split_inclusive('\n') {
        let l = line.trim();
        let quote = l.starts_with('>')
            || (l.starts_with("Am ") && l.contains("schrieb"))
            || (l.starts_with("On ") && l.contains("wrote"))
            || l.starts_with("-----")
            || l.starts_with("Von: ");
        if quote {
            end = pos;
            break;
        }
        pos += line.len();
    }
    &text[..end]
}

const TYPOS: &[(&str, &str)] = &[
    ("garnicht", "gar nicht"),
    ("seperat", "separat"),
    ("nähmlich", "nämlich"),
    ("wiederspiegeln", "widerspiegeln"),
    ("Wiederspruch", "Widerspruch"),
    ("Addresse", "Adresse"),
    ("addresse", "Adresse"),
    ("vieleicht", "vielleicht"),
    ("Vieleicht", "Vielleicht"),
    ("eigendlich", "eigentlich"),
    ("Eigendlich", "Eigentlich"),
    ("tschüß", "tschüss"),
    ("Tschüß", "Tschüss"),
    ("Rythmus", "Rhythmus"),
    ("Packet", "Paket"),
    ("Termiene", "Termine"),
    ("Grüsse", "Grüße"),
    ("Gruss", "Gruß"),
    ("Morgen früh", "morgen früh"),
    ("bischen", "bisschen"),
    ("bißchen", "bisschen"),
    ("dass selbe", "dasselbe"),
    ("das selbe", "dasselbe"),
    ("zuende", "zu Ende"),
    ("Zuende", "Zu Ende"),
    ("aufjedenfall", "auf jeden Fall"),
    ("Aufjedenfall", "Auf jeden Fall"),
    ("bzgl ", "bzgl. "),
];

const ABBREV: &[&str] = &[
    "z.", "B.", "d.", "h.", "u.", "a.", "ca.", "bzw.", "usw.", "etc.", "Nr.", "Str.", "Tel.", "evtl.", "ggf.", "inkl.",
    "zzgl.", "vgl.", "bzgl.", "Hr.", "Fr.", "Dr.", "Mo.", "Di.", "Mi.", "Do.", "Fr.", "Sa.", "So.", "St.", "Jan.",
    "Feb.", "Okt.", "Nov.", "Dez.", "max.", "min.", "u.a.", "z.B.", "d.h.", "o.ä.", "u.U.", "i.d.R.",
];

fn word_around(text: &str, start: usize, end: usize) -> (usize, usize) {
    let mut a = start;
    while a > 0 {
        let prev = text[..a].chars().next_back().unwrap();
        if prev.is_whitespace() {
            break;
        }
        a -= prev.len_utf8();
    }
    let mut b = end;
    while b < text.len() {
        let next = text[b..].chars().next().unwrap();
        if next.is_whitespace() {
            break;
        }
        b += next.len_utf8();
    }
    (a, b)
}

/// Feste Regeln, ganz ohne KI.
pub fn rule_fixes(text: &str) -> Vec<TextFix> {
    let text = own_part(text);
    let mut out: Vec<TextFix> = Vec::new();
    let mut push = |from: String, to: String, why: &str| {
        if from != to && !from.trim().is_empty() && !out.iter().any(|f| f.from == from) {
            out.push(TextFix { from, to, why: why.into() });
        }
    };
    let chars: Vec<(usize, char)> = text.char_indices().collect();
    for (k, &(i, c)) in chars.iter().enumerate() {
        let next = chars.get(k + 1).map(|x| x.1);
        let prev = if k > 0 { Some(chars[k - 1].1) } else { None };
        // Doppelte Leerzeichen mitten im Satz.
        if c == ' ' && next == Some(' ') && prev.is_some_and(|p| !p.is_whitespace()) {
            let mut e = i;
            while text[e..].starts_with(' ') {
                e += 1;
            }
            let (a, _) = word_around(text, i, i);
            let (_, b) = word_around(text, e, e);
            let from = &text[a..b];
            push(from.to_string(), format!("{} {}", text[a..i].trim_end(), text[e..b].trim_start()), "Doppeltes Leerzeichen");
        }
        // Leerzeichen vor Satzzeichen.
        if c == ' ' && matches!(next, Some(',' | '.' | '!' | '?' | ';' | ':')) && prev.is_some_and(|p| p.is_alphanumeric()) {
            let (a, _) = word_around(text, i, i);
            let b = i + 1 + next.unwrap().len_utf8();
            push(text[a..b].to_string(), format!("{}{}", &text[a..i], next.unwrap()), "Kein Leerzeichen vor dem Satzzeichen");
        }
        // Fehlendes Leerzeichen nach Komma/Semikolon (nicht bei Zahlen wie 3,5 oder Links).
        if matches!(c, ',' | ';')
            && next.is_some_and(|n| n.is_alphabetic())
            && prev.is_some_and(|p| p.is_alphabetic())
        {
            let (a, b) = word_around(text, i, i + 1);
            let w = &text[a..b];
            if !w.contains("://") && !w.contains('@') {
                push(w.to_string(), w.replacen(c, &format!("{c} "), 1), "Leerzeichen nach dem Komma");
            }
        }
        // Fehlendes Leerzeichen nach Satzende vor einem großen Buchstaben („Danke.Bis morgen“).
        if matches!(c, '.' | '!' | '?')
            && next.is_some_and(|n| n.is_uppercase())
            && prev.is_some_and(|p| p.is_alphanumeric())
        {
            let (a, b) = word_around(text, i, i + 1);
            let w = &text[a..b];
            let left = &text[a..i + 1];
            if !w.contains("://") && !w.contains('@') && !w.contains("www") && !ABBREV.contains(&left) {
                push(w.to_string(), w.replacen(c, &format!("{c} "), 1), "Leerzeichen nach dem Satzende");
            }
        }
    }
    // Satzanfang klein: nach . ! ? und Leerzeichen, nicht nach Abkürzungen.
    let words: Vec<&str> = text.split_whitespace().collect();
    for w in words.windows(2) {
        let (a, b) = (w[0], w[1]);
        let ends = a.ends_with(['.', '!', '?']) && !ABBREV.contains(&a) && !a.chars().rev().nth(1).is_some_and(|c| c.is_ascii_digit());
        let first = b.chars().next();
        if ends && first.is_some_and(|c| c.is_lowercase()) && !b.contains("://") && !b.contains('@') && a.len() > 2 {
            let cap: String = b.chars().next().unwrap().to_uppercase().chain(b.chars().skip(1)).collect();
            push(format!("{a} {b}"), format!("{a} {cap}"), "Satzanfang groß");
        }
        // Doppeltes Wort.
        let clean = |s: &str| s.trim_matches(|c: char| !c.is_alphanumeric()).to_lowercase();
        if clean(a).len() > 1 && clean(a) == clean(b) && a.chars().all(|c| c.is_alphabetic()) {
            push(format!("{a} {b}"), b.to_string(), "Wort doppelt");
        }
    }
    // Ganz am Anfang klein („hallo Anna“).
    if let Some(first) = text.split_whitespace().next() {
        if first.chars().next().is_some_and(|c| c.is_lowercase()) && !first.contains('@') && !first.contains("://") {
            let cap: String = first.chars().next().unwrap().to_uppercase().chain(first.chars().skip(1)).collect();
            push(first.to_string(), cap, "Am Anfang groß");
        }
    }
    for (bad, good) in TYPOS {
        if bad.ends_with(' ') {
            if text.contains(bad) {
                push(bad.to_string(), good.to_string(), "Abkürzung mit Punkt");
            }
            continue;
        }
        for (idx, _) in text.match_indices(bad) {
            let before_ok = text[..idx].chars().next_back().map_or(true, |c| !c.is_alphanumeric());
            let after_ok = text[idx + bad.len()..].chars().next().map_or(true, |c| !c.is_alphanumeric());
            if before_ok && after_ok {
                push(bad.to_string(), good.to_string(), "Rechtschreibung");
                break;
            }
        }
    }
    out
}

/// Anweisung an die KI.
pub fn prompt(text: &str) -> (String, String) {
    let system = "Du bist ein sorgfältiges Lektorat für deutsche E-Mails. Prüfe Rechtschreibung, Groß- und \
Kleinschreibung, Zeichensetzung (besonders Kommas) und Grammatik. Ändere nichts am Stil, an Namen, \
Adressen, Links, Zahlen oder an der Anrede. Antworte NUR mit einem JSON-Array, ohne weiteren Text: \
[{\"from\":\"…\",\"to\":\"…\",\"why\":\"…\"}]. \"from\" muss wörtlich und eindeutig im Text vorkommen \
(nimm ein, zwei Nachbarwörter dazu), \"to\" ist die korrigierte Fassung genau dieses Ausschnitts, \"why\" \
ein kurzer Grund mit höchstens fünf Wörtern. Keine Fehler: []."
        .to_string();
    let user = format!("Text der E-Mail:\n\n{text}");
    (system, user)
}

/// Antwort der KI lesen; nur Korrekturen, deren `from` wirklich im Text steht.
pub fn parse_ai(answer: &str, text: &str) -> Vec<TextFix> {
    let start = answer.find('[');
    let end = answer.rfind(']');
    let (Some(s), Some(e)) = (start, end) else { return Vec::new() };
    if e < s {
        return Vec::new();
    }
    let raw: Vec<serde_json::Value> = serde_json::from_str(&answer[s..=e]).unwrap_or_default();
    let mut out: Vec<TextFix> = Vec::new();
    let field = |v: &serde_json::Value, k: &str| v.get(k).and_then(|x| x.as_str()).unwrap_or("").to_string();
    for r in raw {
        let (from, to, why) = (field(&r, "from"), field(&r, "to"), field(&r, "why"));
        if from.is_empty() || from == to || !text.contains(&from) || out.iter().any(|f| f.from == from) {
            continue;
        }
        out.push(TextFix { from, to, why: why.trim().to_string() });
    }
    out
}

/// KI-Korrekturen zuerst, dazu Regel-Treffer, die die KI nicht schon abdeckt.
pub fn merge(ai: Vec<TextFix>, rules: Vec<TextFix>) -> Vec<TextFix> {
    let mut out = ai;
    for r in rules {
        if !out.iter().any(|f| f.from.contains(&r.from) || r.from.contains(&f.from)) {
            out.push(r);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tos(t: &str) -> Vec<(String, String)> {
        rule_fixes(t).into_iter().map(|f| (f.from, f.to)).collect()
    }

    #[test]
    fn finds_the_usual_slips() {
        let f = tos("hallo Anna,\n\nich komme morgen , vieleicht um 10:30.Bis dann  und danke danke.");
        assert!(f.contains(&("hallo".into(), "Hallo".into())), "{f:?}");
        assert!(f.contains(&("morgen ,".into(), "morgen,".into())), "{f:?}");
        assert!(f.contains(&("vieleicht".into(), "vielleicht".into())), "{f:?}");
        assert!(f.contains(&("10:30.Bis".into(), "10:30. Bis".into())), "{f:?}");
        assert!(f.contains(&("dann  und".into(), "dann und".into())), "{f:?}");
        assert!(f.contains(&("danke danke.".into(), "danke.".into())), "{f:?}");
    }

    #[test]
    fn leaves_numbers_links_and_abbreviations_alone() {
        let f = tos("Es kostet 3,50 Euro, siehe www.klug.de oder z. B. die Mail an a.b@c.de. Danke.");
        assert!(f.is_empty(), "{f:?}");
    }

    #[test]
    fn ignores_the_quoted_history() {
        let t = "Hallo Anna,\n\ndanke dir.\n\nAm 12.12.2026 schrieb Bob:\n> vieleicht  morgen";
        assert!(tos(t).is_empty(), "{:?}", tos(t));
    }

    #[test]
    fn reads_ai_answers_and_drops_inventions() {
        let text = "Ich hoffe das es dir gut geht.";
        let a = r#"Hier: [{"from":"hoffe das es","to":"hoffe, dass es","why":"dass mit Komma"},{"from":"gibt es nicht","to":"x","why":"?"}]"#;
        let f = parse_ai(a, text);
        assert_eq!(f.len(), 1);
        assert_eq!(f[0].to, "hoffe, dass es");
        let m = merge(f, rule_fixes("ich hoffe das es dir gut geht."));
        assert!(m.iter().any(|x| x.to == "Ich"));
    }
}
