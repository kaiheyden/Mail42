//! Aufgeräumte Ansicht für Antwortketten: oben die neue Nachricht in normaler Größe, darunter
//! eingeklappt die Signatur und jede frühere Nachricht als eigener, sauberer Block (Absender · Datum,
//! Text ohne „>“-Zeichen). Nur Anzeige: Antworten und Weiterleiten zitieren weiter das Original.

/// Eine frühere Nachricht aus dem Verlauf.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Earlier {
    pub who: String,
    pub when: String,
    pub body: String,
}

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct CleanMail {
    pub body: String,
    pub signature: String,
    pub earlier: Vec<Earlier>,
}

/// Zerlegt den Text einer Mail. `None`, wenn kein Verlauf drin ist (dann bleibt die Mail, wie sie ist).
pub(crate) fn split(text: &str) -> Option<CleanMail> {
    split_text(&tidy(text))
}

/// Wie `split`, aber Web-Links („Preisliste 2027 <https://…>“) bleiben als Marke erhalten und
/// werden in `to_html` wieder anklickbar (Kai 30.12.2026: Download-Links fehlten).
pub(crate) fn split_keeping_links(text: &str) -> Option<CleanMail> {
    split_text(&tidy_with(text, true))
}

const LINK_OPEN: char = '\u{E000}';
const LINK_CLOSE: char = '\u{E001}';

fn split_text(text: &str) -> Option<CleanMail> {
    let text = text.to_string();
    let lines: Vec<String> = text
        .replace("\r\n", "\n")
        .split('\n')
        .map(|l| l.trim_end().replace('\u{a0}', " "))
        .collect();
    let lines: Vec<&str> = lines.iter().map(String::as_str).collect();
    let at = first_header(&lines)?;
    let own: Vec<&str> = lines[..at].to_vec();
    if own.iter().all(|l| l.trim().is_empty()) {
        return None;
    }
    let (body, signature) = cut_signature(&own);
    let earlier = chain(&lines[at..]);
    if earlier.is_empty() {
        return None;
    }
    Some(CleanMail {
        body,
        signature,
        earlier,
    })
}

/// Index der ersten Zeile, mit der der Verlauf beginnt.
fn first_header(lines: &[&str]) -> Option<usize> {
    (0..lines.len()).find(|&i| header_at(lines, i).is_some() || quoted(lines[i]))
}

fn quoted(line: &str) -> bool {
    line.trim_start().starts_with('>')
}

fn unquote(line: &str) -> &str {
    let l = line.trim_start();
    match l.strip_prefix('>') {
        Some(rest) => rest.strip_prefix(' ').unwrap_or(rest),
        None => line,
    }
}

/// Erkennt eine Zitat-Einleitung ab Zeile `i`: (Absender, Datum, Anzahl Zeilen).
fn header_at(lines: &[&str], i: usize) -> Option<(String, String, usize)> {
    let l = lines[i].trim();
    if l.is_empty() {
        return None;
    }
    let lower = l.to_lowercase();
    // Outlook: Trennlinie oder „-----Ursprüngliche Nachricht-----“, dann Von/Gesendet/An/Betreff.
    let rule = lower.starts_with("-----original")
        || lower.starts_with("----- original")
        || lower.starts_with("-----ursprüngliche")
        || lower.starts_with("----- ursprüngliche")
        || forward_marker(&lower)
        || (l.len() >= 10 && l.chars().all(|c| c == '_'));
    let start = if rule { i + 1 } else { i };
    if let Some(block) = outlook_block(lines, start) {
        return Some((block.0, block.1, block.2 + (start - i)));
    }
    if rule && (lower.contains("nachricht") || lower.contains("message"))
        || lower.starts_with("-----original")
    {
        return Some((String::new(), String::new(), 1));
    }
    // Zwei Zeilen zusammen prüfen: lange Einleitungen brechen oft um.
    let joined = match lines.get(i + 1) {
        Some(next) if !l.ends_with(':') && next.trim().ends_with(':') && !quoted(next) => {
            Some(format!("{l} {}", next.trim()))
        }
        _ => None,
    };
    for (text, n) in [(l.to_string(), 1), (joined.unwrap_or_default(), 2)] {
        if text.is_empty() || !text.ends_with(':') || text.chars().count() > 220 {
            continue;
        }
        if let Some(found) = intro(&text) {
            return Some((found.0, found.1, n));
        }
    }
    None
}

/// „Am 12.11.2026 um 18:48 schrieb Kai <k@x>:“, „Kai schrieb am 10.11.2026 um 14:29 Uhr:“,
/// „On Mon, Nov 10, 2026 at 2:29 PM Kai <k@x> wrote:“.
fn intro(text: &str) -> Option<(String, String)> {
    let t = text.trim_end_matches(':').trim();
    if let Some(rest) = t.strip_prefix("Am ") {
        let pos = rest.find(" schrieb ")?;
        return Some((name(&rest[pos + 9..]), rest[..pos].trim().to_string()));
    }
    if let Some(pos) = t.find(" schrieb am ") {
        let when = t[pos + 12..].trim().trim_end_matches(" Uhr").trim();
        return Some((name(&t[..pos]), when.to_string()));
    }
    if let Some(rest) = t.strip_prefix("On ") {
        let body = rest.strip_suffix(" wrote")?;
        // Ende der Uhrzeit suchen: „14:29“, optional „ AM“/„ PM“, dann kommt der Name.
        let b = body.as_bytes();
        let mut cut = None;
        for k in 1..b.len().saturating_sub(2) {
            if b[k] == b':'
                && b[k - 1].is_ascii_digit()
                && b[k + 1].is_ascii_digit()
                && b[k + 2].is_ascii_digit()
            {
                let mut e = k + 3;
                for suffix in [" AM", " PM", " am", " pm"] {
                    if body[e..].starts_with(suffix) {
                        e += suffix.len();
                    }
                }
                cut = Some(e);
            }
        }
        let (when, who) = match cut {
            Some(e) => (&body[..e], body[e..].trim_start_matches(',')),
            None => match body.rfind(", ") {
                Some(p) => (&body[..p], &body[p + 2..]),
                None => (body, ""),
            },
        };
        return Some((name(who), when.trim().to_string()));
    }
    if t.ends_with(" wrote") || t.ends_with(" schrieb") {
        let who = t.trim_end_matches(" wrote").trim_end_matches(" schrieb");
        return Some((name(who), String::new()));
    }
    None
}

/// Outlook-Kopf: „Von: …“ und in den nächsten Zeilen „Gesendet:“/„Datum:“/„Sent:“/„Date:“.
fn outlook_block(lines: &[&str], i: usize) -> Option<(String, String, usize)> {
    let first = lines.get(i)?.trim();
    let from = first
        .strip_prefix("Von:")
        .or_else(|| first.strip_prefix("From:"))?;
    let mut when = String::new();
    let mut n = 1;
    while let Some(l) = lines.get(i + n) {
        let l = l.trim();
        let key = l.split(':').next().unwrap_or("").to_lowercase();
        if ![
            "gesendet",
            "datum",
            "sent",
            "date",
            "an",
            "to",
            "cc",
            "betreff",
            "subject",
            "wichtigkeit",
            "importance",
        ]
        .contains(&key.as_str())
            || n > 7
        {
            break;
        }
        if ["gesendet", "datum", "sent", "date"].contains(&key.as_str()) {
            when = l[key.len() + 1..].trim().to_string();
        }
        n += 1;
    }
    if when.is_empty() {
        return None;
    }
    Some((name(from), when, n))
}

/// „Kai Heyden <k@x>“ → „Kai Heyden“, „"Kai" <k@x>“ → „Kai“, nur Adresse bleibt Adresse.
fn name(s: &str) -> String {
    let s = s.trim().trim_matches(['"', '\'']).trim();
    if let Some(lt) = s.find('<') {
        let before = s[..lt].trim().trim_matches(['"', '\'']).trim();
        if !before.is_empty() {
            return before.to_string();
        }
        return s[lt + 1..].trim_end_matches('>').trim().to_string();
    }
    s.trim_start_matches("mailto:").to_string()
}

/// Die Kette ab der ersten Einleitung: jede frühere Nachricht einzeln.
fn chain(lines: &[&str]) -> Vec<Earlier> {
    let mut out = vec![];
    let mut rest: Vec<String> = lines.iter().map(|l| l.to_string()).collect();
    for _ in 0..30 {
        let refs: Vec<&str> = rest.iter().map(String::as_str).collect();
        let (who, when, n) = header_at(&refs, 0).unwrap_or_default();
        let mut after: Vec<&str> = refs[n..].to_vec();
        while after.first().is_some_and(|l| l.trim().is_empty()) {
            after.remove(0);
        }
        // Zitiert („>“): den Block nehmen und eine Ebene abziehen.
        let content: Vec<String> = if after.first().is_some_and(|l| quoted(l)) {
            after
                .iter()
                .take_while(|l| quoted(l) || l.trim().is_empty())
                .map(|l| unquote(l).to_string())
                .collect()
        } else {
            after.iter().map(|l| l.to_string()).collect()
        };
        let content_refs: Vec<&str> = content.iter().map(String::as_str).collect();
        let next = (1..content_refs.len()).find(|&k| {
            header_at(&content_refs, k).is_some()
                || (quoted(content_refs[k]) && !quoted(content_refs[0]))
        });
        let body_lines = &content_refs[..next.unwrap_or(content_refs.len())];
        let (body, _sig) = cut_signature(body_lines);
        if !body.is_empty() || !who.is_empty() {
            out.push(Earlier { who, when, body });
        }
        match next {
            Some(k) => rest = content[k..].to_vec(),
            None => break,
        }
    }
    out
}

const GREETINGS: &[&str] = &[
    "mit freundlichen grüßen",
    "mit freundlichen grüssen",
    "freundliche grüße",
    "freundliche grüsse",
    "viele grüße",
    "viele grüsse",
    "beste grüße",
    "beste grüsse",
    "herzliche grüße",
    "liebe grüße",
    "lg",
    "mfg",
    "gruß",
    "grüße",
    "best regards",
    "kind regards",
    "regards",
    "best",
    "cheers",
    "vielen dank und freundliche grüße",
    "vielen dank und viele grüße",
];

/// Trennt die Signatur ab: nach „-- “ alles, sonst nach Gruß und Name der Rest (Firma, Telefon, …).
fn cut_signature(lines: &[&str]) -> (String, String) {
    let mut lines: Vec<&str> = lines.to_vec();
    while lines.last().is_some_and(|l| l.trim().is_empty()) {
        lines.pop();
    }
    while lines.first().is_some_and(|l| l.trim().is_empty()) {
        lines.remove(0);
    }
    let join = |v: &[&str]| v.join("\n").trim().to_string();
    if let Some(p) = lines.iter().position(|l| *l == "--" || *l == "-- ") {
        return (join(&lines[..p]), join(&lines[p + 1..]));
    }
    let from = lines.len().saturating_sub(18);
    let greet = (from..lines.len()).rev().find(|&i| {
        let l = lines[i]
            .trim()
            .trim_end_matches([',', '!', '.'])
            .to_lowercase();
        GREETINGS.contains(&l.as_str())
    });
    if let Some(g) = greet {
        // Gruß und der Name darunter bleiben; ab drei weiteren Zeilen ist der Rest Signatur.
        let name = (g + 1..lines.len()).find(|&i| !lines[i].trim().is_empty());
        if let Some(n) = name {
            let tail = &lines[n + 1..];
            if tail.iter().filter(|l| !l.trim().is_empty()).count() >= 2 {
                return (join(&lines[..=n]), join(tail));
            }
        }
    }
    (join(&lines), String::new())
}

/// Zeile, mit der eine Weiterleitung beginnt („---------- Forwarded message ---------“,
/// „-------- Weitergeleitete Nachricht --------“, „Anfang der weitergeleiteten Nachricht:“).
fn forward_marker(lower: &str) -> bool {
    let l = lower.trim_matches(|c: char| c == '-' || c == ' ' || c == ':');
    l == "forwarded message"
        || l == "weitergeleitete nachricht"
        || l == "begin forwarded message"
        || l == "anfang der weitergeleiteten nachricht"
        || l == "original message" && lower.starts_with('-')
}

/// Ist die Mail eine Weiterleitung? Am Betreff („WG:“, „Fwd:“) oder an der Einleitungszeile.
pub(crate) fn is_forward(subject: &str, text: &str) -> bool {
    let s = subject.trim_start().to_lowercase();
    ["wg:", "fw:", "fwd:", "wtr:", "tr:"]
        .iter()
        .any(|p| s.starts_with(p))
        || text
            .lines()
            .take(80)
            .any(|l| forward_marker(&l.trim().to_lowercase()))
}

/// Linkreste aus Textmails weg: „<tel:0049…>“, „<mailto:a@b>“, „<https://…>“ stehen meist
/// neben dem sichtbaren Text und stören nur.
pub(crate) fn tidy(text: &str) -> String {
    tidy_with(text, false)
}

fn tidy_with(text: &str, keep_web: bool) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(lt) = rest.find('<') {
        out.push_str(&rest[..lt]);
        let after = &rest[lt + 1..];
        let lower: String = after.chars().take(8).collect::<String>().to_lowercase();
        let link = ["tel:", "mailto:", "http://", "https://", "sip:", "callto:"]
            .iter()
            .any(|p| lower.starts_with(p));
        match (link, after.find('>')) {
            (true, Some(gt)) if !after[..gt].contains(char::is_whitespace) => {
                if keep_web && lower.starts_with("http") {
                    out.push(LINK_OPEN);
                    out.push_str(&after[..gt]);
                    out.push(LINK_CLOSE);
                }
                rest = &after[gt + 1..];
                // Ein Leerzeichen davor reicht, nicht zwei.
                if out.ends_with(' ') && rest.starts_with(' ') {
                    rest = &rest[1..];
                }
            }
            _ => {
                out.push('<');
                rest = after;
            }
        }
    }
    out.push_str(rest);
    out
}

/// Das HTML für den Lesebereich (wird wie eine Textmail in die Seite gesetzt). Bei einer
/// Weiterleitung steht die weitergeleitete Mail offen als ruhige Karte unter der Notiz.
pub(crate) fn to_html(c: &CleanMail, forward: bool, linkify: impl Fn(&str) -> String) -> String {
    let text = |s: &str| with_links(s, &linkify);
    let mut out = format!("<div class=\"m42-text\">{}</div>", text(&c.body));
    let mut earlier: &[Earlier] = &c.earlier;
    // Bei einer Weiterleitung ist der weitergeleitete Inhalt das Wichtige: alles offen zeigen,
    // auch wenn jemand eine Weiterleitung weitergeleitet hat (Kai 30.12.2026).
    while forward {
        if let Some(e) = earlier.first() {
            out.push_str("<div class=\"m42-fwd\"><div class=\"m42-msg-h\">Weitergeleitet");
            if !e.who.is_empty() {
                out.push_str(&format!(" · <b>{}</b>", html_escape::encode_text(&e.who)));
            }
            if !e.when.is_empty() {
                out.push_str(&format!(" · {}", html_escape::encode_text(&e.when)));
            }
            out.push_str(&format!(
                "</div><div class=\"m42-text\">{}</div></div>",
                text(&e.body)
            ));
            earlier = &earlier[1..];
        } else {
            break;
        }
    }
    if earlier.is_empty() && c.signature.is_empty() {
        return out;
    }
    let n = earlier.len();
    let mut label = vec![];
    if !c.signature.is_empty() {
        label.push("Signatur".to_string());
    }
    if n == 1 {
        label.push("1 frühere Nachricht".to_string());
    } else if n > 1 {
        label.push(format!("{n} frühere Nachrichten"));
    }
    out.push_str(&format!(
        "<details class=\"m42-more m42-thread\">{}",
        crate::mime::fold_summary(&format!("{} anzeigen", label.join(" und ")))
    ));
    if !c.signature.is_empty() {
        out.push_str(&format!(
            "<div class=\"m42-text m42-sig\">{}</div>",
            text(&c.signature)
        ));
    }
    for e in earlier {
        out.push_str("<div class=\"m42-msg\"><div class=\"m42-msg-h\">");
        let who = if e.who.is_empty() {
            "Frühere Nachricht"
        } else {
            &e.who
        };
        out.push_str(&format!("<b>{}</b>", html_escape::encode_text(who)));
        if !e.when.is_empty() {
            out.push_str(&format!(" · {}", html_escape::encode_text(&e.when)));
        }
        out.push_str(&format!(
            "</div><div class=\"m42-text\">{}</div></div>",
            text(&e.body)
        ));
    }
    out.push_str("</details>");
    out
}

/// Text mit Link-Marken als HTML: der Text vor dem Link (gleiche oder vorige Zeile, ohne Aufzählungszeichen)
/// wird zum Link; steht davor nichts Passendes, kommt ein kleines „Link öffnen“.
fn with_links(s: &str, linkify: &impl Fn(&str) -> String) -> String {
    let mut out = String::new();
    let mut rest = s;
    while let Some(a) = rest.find(LINK_OPEN) {
        let Some(b) = rest[a..].find(LINK_CLOSE).map(|b| a + b) else { break };
        let before = &rest[..a];
        let url = &rest[a + LINK_OPEN.len_utf8()..b];
        let href = html_escape::encode_double_quoted_attribute(url);
        // Letzte nicht leere Zeile vor dem Link.
        let trimmed = before.trim_end();
        let line_start = trimmed.rfind('\n').map(|i| i + 1).unwrap_or(0);
        let line = &trimmed[line_start..];
        let lead = line.len() - line.trim_start_matches([' ', '\t', '*', '-', '•']).len();
        let label = &line[lead..];
        if !label.trim().is_empty() && !label.contains("://") && label.chars().count() <= 120 {
            out.push_str(&linkify(&html_escape::encode_text(&trimmed[..line_start + lead])));
            out.push_str(&format!("<a href=\"{href}\">{}</a>", html_escape::encode_text(label)));
            out.push_str(&html_escape::encode_text(&before[trimmed.len()..]));
        } else {
            out.push_str(&linkify(&html_escape::encode_text(before)));
            out.push_str(&format!(" <a href=\"{href}\">Link öffnen</a>"));
        }
        rest = &rest[b + LINK_CLOSE.len_utf8()..];
    }
    out.push_str(&linkify(&html_escape::encode_text(rest)));
    out.replace([LINK_OPEN, LINK_CLOSE], "")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn forwarded_forward_keeps_content_and_download_links() {
        let t = "Hi,\n\nhier die Preisliste.\n\nLG\nErika\n\n-------- Weitergeleitete Nachricht --------\nBetreff: \tWG: Preise 2027\nDatum: \tMo, 21 Dec 2026 08:09:22 +0100\nVon: \tErika <info@example.org>\nAn: \tErika <e@example.org>\n\n\n-------- Weitergeleitete Nachricht --------\nBetreff: \tPreise 2027\nDatum: \tFr, 18 Dec 2026 09:45:48 -0600\nVon: \tHersteller <h@example.com>\nAn: \tx@example.org\n\nSehr geehrte Damen und Herren,\n\n  * Brand: Preisliste Brand 2027\n    <https://dl.example.com/a?b=1&c=2>\n\nMehr unter Webseite <https://example.com/x>\n";
        let c = split_keeping_links(t).unwrap();
        let html = to_html(&c, true, |s| s.to_string());
        assert!(html.contains("<a href=\"https://dl.example.com/a?b=1&amp;c=2\">Brand: Preisliste Brand 2027</a>"), "{html}");
        assert!(html.contains("<a href=\"https://example.com/x\">Mehr unter Webseite</a>"), "{html}");
        assert!(html.contains("Sehr geehrte Damen"), "{html}");
        assert!(!html.contains("<details"), "{html}");
        assert!(!html.contains('\u{E000}'));
        // Ohne Links (Chat, Vorschau) bleibt alles wie bisher.
        assert!(!split(t).unwrap().earlier.iter().any(|e| e.body.contains("https://dl.")));
    }

    const KAI: &str = "Guten Tag Frau Koerfer,\n\nhiermit bestätige ich den Termin am Montag.\n\nMit freundlichen Grüßen\n\nKai Heyden\nVertrieb\nSicherheitstechnik Klug\nTelefon: 0123\n\nAm 12.11.2026 um 18:48 schrieb Kai Heyden <k@klug.example>:\n> Guten Tag Frau Koerfer,\n>\n> vielen Dank für Ihre Rückmeldung.\n>\n> Mit freundlichen Grüßen\n>\n> Kai Heyden\n> Sicherheitstechnik Klug\n> Web: www.example.de\n>\n> Susan Koerfer schrieb am 10.11.2026 um 14:29 Uhr:\n>> Guten Tag Herr Heyden,\n>>\n>> ja, machen Sie es so.\n>>\n>> Am 06.11.2026 um 18:38 schrieb k.heyden <k@klug.example>:\n>>> Hallo Frau Koerfer,\n>>> ich habe mit dem Techniker gesprochen.\n";

    #[test]
    fn plain_reply_chain_is_split() {
        let c = split(KAI).unwrap();
        assert_eq!(c.body, "Guten Tag Frau Koerfer,\n\nhiermit bestätige ich den Termin am Montag.\n\nMit freundlichen Grüßen\n\nKai Heyden");
        assert!(c.signature.starts_with("Vertrieb"));
        assert_eq!(c.earlier.len(), 3);
        assert_eq!(
            (c.earlier[0].who.as_str(), c.earlier[0].when.as_str()),
            ("Kai Heyden", "12.11.2026 um 18:48")
        );
        assert!(c.earlier[0].body.ends_with("Kai Heyden"));
        assert_eq!(
            (c.earlier[1].who.as_str(), c.earlier[1].when.as_str()),
            ("Susan Koerfer", "10.11.2026 um 14:29")
        );
        assert_eq!(
            c.earlier[1].body,
            "Guten Tag Herr Heyden,\n\nja, machen Sie es so."
        );
        assert_eq!(c.earlier[2].who, "k.heyden");
        assert!(c.earlier[2].body.contains("Techniker"));
        assert!(!to_html(&c, false, |s| s.to_string()).contains("&gt;"));
    }

    #[test]
    fn outlook_and_gmail_heads() {
        let o = split("Passt.\n\nVon: Anna Schmidt <anna@example.com>\nGesendet: Montag, 7. Dezember 2026 09:12\nAn: Kai\nBetreff: Termin\n\nGeht Montag?\n").unwrap();
        assert_eq!(o.body, "Passt.");
        assert_eq!(
            o.earlier,
            vec![Earlier {
                who: "Anna Schmidt".into(),
                when: "Montag, 7. Dezember 2026 09:12".into(),
                body: "Geht Montag?".into()
            }]
        );
        let g = split("Danke!\n\nOn Mon, Nov 10, 2026 at 2:29 PM Susan Koerfer <s@example.com>\nwrote:\n\n> Hallo\n").unwrap();
        assert_eq!(
            (g.earlier[0].who.as_str(), g.earlier[0].when.as_str()),
            ("Susan Koerfer", "Mon, Nov 10, 2026 at 2:29 PM")
        );
        assert_eq!(g.earlier[0].body, "Hallo");
        // Ohne Verlauf oder ohne eigenen Text: keine aufgeräumte Ansicht.
        assert!(split("Nur Text.\n\nGruß Kai").is_none());
        assert!(split("> nur zitiert").is_none());
    }

    #[test]
    fn forwards_show_the_forwarded_mail_as_a_card() {
        let t = "anbei zur Info.\n\nKomm. Körfer\n\nBeste Grüße\nMatthias\n\n---------- Forwarded message ---------\nFrom: i-Alarm Vertrieb <v@i.example>\nDate: Mi., 2. Dez. 2026 um 10:12\nSubject: Auftragsbestätigung\nTo: <m@k.example>\n\nherzlichen Dank für Ihren Auftrag.\n\nMit freundlichen Grüßen / Kind regards,\n\nMaria Moros\nSales\n<tel:0049211> +49 211\n";
        assert!(is_forward("WG: Auftragsbestätigung", ""));
        assert!(is_forward("Auftrag", t));
        assert!(!is_forward("AW: Auftrag", "Hallo"));
        let c = split(t).unwrap();
        assert_eq!(c.earlier[0].who, "i-Alarm Vertrieb");
        let html = to_html(&c, true, |s| s.to_string());
        assert!(
            html.contains("m42-fwd") && html.contains("Weitergeleitet · <b>i-Alarm Vertrieb</b>")
        );
        assert!(!html.contains("tel:"));
        assert_eq!(
            tidy("Ruf an <tel:0049> +49 oder <mailto:a@b> a@b, a < b"),
            "Ruf an +49 oder a@b, a < b"
        );
    }
}
