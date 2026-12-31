//! Mails lesen (MIME) und für die Anzeige aufbereiten.

use base64::Engine as _;
use mail_parser::{Message, MessageParser, MimeHeaders, PartType};

use crate::model::Attachment;
use crate::theme::{ThemeColors, ThemeTypography};

/// Was beim Abgleich aus einer Mail gelesen und gespeichert wird.
#[derive(Debug, Clone, Default)]
pub(crate) struct Parsed {
    pub message_id: String,
    /// Message-IDs der Mails, auf die diese antwortet (References und In-Reply-To, ohne spitze Klammern).
    pub refs: Vec<String>,
    pub subject: String,
    pub from_name: String,
    pub from_email: String,
    /// Empfänger als E-Mail-Adressen (klein geschrieben).
    pub to_emails: Vec<String>,
    pub date: i64,
    pub preview: String,
    pub has_attachments: bool,
    pub is_newsletter: bool,
    pub has_invite: bool,
    pub is_invoice: bool,
}

/// Worauf die Mail antwortet: alle Message-IDs aus References und In-Reply-To, jede nur einmal.
pub(crate) fn thread_refs(m: &Message<'_>) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    for value in [m.references(), m.in_reply_to()] {
        let ids: Vec<&str> = match value.as_text_list() {
            Some(list) => list.iter().map(|s| s.as_ref()).collect(),
            None => value.as_text().into_iter().collect(),
        };
        for id in ids {
            let bare = id.trim_matches(|c| c == '<' || c == '>' || c == ' ');
            if !bare.is_empty() && !out.iter().any(|x| x == bare) {
                out.push(bare.to_string());
            }
        }
    }
    out
}

pub(crate) fn parse(raw: &[u8]) -> Option<Message<'_>> {
    MessageParser::default().parse(raw)
}

fn addr_list(a: Option<&mail_parser::Address<'_>>) -> Vec<(String, String)> {
    a.map(|a| {
        a.iter()
            .map(|x| {
                (
                    x.name().unwrap_or_default().trim().to_string(),
                    x.address().unwrap_or_default().trim().to_lowercase(),
                )
            })
            .collect()
    })
    .unwrap_or_default()
}

pub(crate) fn display_addr(name: &str, email: &str) -> String {
    if name.is_empty() {
        email.to_string()
    } else if email.is_empty() {
        name.to_string()
    } else {
        format!("{name} <{email}>")
    }
}

const INVOICE_WORDS: [&str; 7] = [
    "rechnung",
    "invoice",
    "beleg",
    "quittung",
    "receipt",
    "zahlungserinnerung",
    "gutschrift",
];

/// Der ganze lesbare Text einer Mail für die Volltextsuche (Kai, 12.12.2026): Textteil oder HTML als Text,
/// dazu die Namen der Anhänge. Verschlüsseltes bleibt leer. Höchstens etwa 30.000 Zeichen.
pub(crate) fn search_text(raw: &[u8]) -> String {
    let Some(m) = parse(raw) else { return String::new() };
    if mail_parser::MimeHeaders::is_content_type(&m, "multipart", "encrypted") {
        return String::new();
    }
    let html_only = m
        .text_body
        .first()
        .and_then(|&i| m.parts.get(i as usize))
        .map(|p| matches!(p.body, mail_parser::PartType::Html(_)))
        .unwrap_or(false);
    let mut text = if html_only {
        m.body_html(0).map(|h| html_text(&h)).unwrap_or_default()
    } else {
        let t = m.body_text(0).map(|t| t.into_owned()).unwrap_or_default();
        if looks_like_html(&t) { html_text(&t) } else { t }
    };
    if text.contains("-----BEGIN PGP MESSAGE-----") {
        text.clear();
    }
    let mut out: String = text.chars().take(30_000).collect();
    for p in m.attachments() {
        if let Some(name) = p.attachment_name() {
            out.push('\n');
            out.push_str(name);
        }
    }
    out
}

/// Suchbegriffe als FTS5-Abfrage: jedes Wort als Wortanfang, alle müssen vorkommen. None, wenn nichts übrig bleibt.
pub(crate) fn fts_query(text: &str) -> Option<String> {
    let words: Vec<String> = text
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(|w| format!("\"{}\"*", w))
        .collect();
    (!words.is_empty()).then(|| words.join(" "))
}

pub(crate) fn summarize(raw: &[u8], fallback_date: i64) -> Parsed {
    let Some(m) = parse(raw) else {
        return Parsed {
            subject: "(Nicht lesbar)".into(),
            date: fallback_date,
            ..Default::default()
        };
    };
    let from = addr_list(m.from());
    let (from_name, from_email) = from.into_iter().next().unwrap_or_default();
    let subject = m.subject().unwrap_or("").trim().to_string();
    let attachment_names: Vec<String> = m
        .attachments()
        .map(|p| p.attachment_name().unwrap_or("").to_lowercase())
        .collect();
    let has_invite = m.parts.iter().any(|p| {
        p.content_type()
            .map(|ct| {
                ct.ctype().eq_ignore_ascii_case("text")
                    && ct
                        .subtype()
                        .map(|s| s.eq_ignore_ascii_case("calendar"))
                        .unwrap_or(false)
            })
            .unwrap_or(false)
    }) || attachment_names.iter().any(|n| n.ends_with(".ics"));
    let lower_subject = subject.to_lowercase();
    let is_invoice = INVOICE_WORDS
        .iter()
        .any(|w| lower_subject.contains(w) || attachment_names.iter().any(|n| n.contains(w)));
    let mut to_emails: Vec<String> = addr_list(m.to()).into_iter().map(|(_, e)| e).collect();
    to_emails.extend(addr_list(m.cc()).into_iter().map(|(_, e)| e));
    Parsed {
        message_id: m.message_id().unwrap_or("").to_string(),
        refs: thread_refs(&m),
        subject,
        from_name,
        from_email,
        to_emails,
        date: m.date().map(|d| d.to_timestamp()).unwrap_or(fallback_date),
        preview: preview_text(&m),
        // Bei verschlüsselten Mails ist der „Anhang“ nur die Verpackung.
        has_attachments: m.attachment_count() > 0
            && !mail_parser::MimeHeaders::is_content_type(&m, "multipart", "encrypted")
            && !attachment_names.iter().all(|n| n.ends_with(".ics")),
        is_newsletter: m.header("List-Unsubscribe").is_some() || m.header("List-Id").is_some(),
        has_invite,
        is_invoice,
    }
}

fn preview_text(m: &Message<'_>) -> String {
    // Nur HTML: selbst in Text umwandeln, damit Absätze getrennt bleiben („…Sicherheitstechnik Die Woche“
    // statt „SicherheitstechnikDie Woche“) und Kopf, Stile und Skripte sicher wegfallen.
    let html_only = m
        .text_body
        .first()
        .and_then(|&i| m.parts.get(i as usize))
        .map(|p| matches!(p.body, mail_parser::PartType::Html(_)))
        .unwrap_or(false);
    let text = if html_only {
        m.body_html(0).map(|h| html_text(&h)).unwrap_or_default()
    } else {
        let t = m.body_text(0).map(|t| t.into_owned()).unwrap_or_default();
        // Manche Absender (z. B. Apple) stecken HTML in den Textteil: dann wie HTML behandeln.
        if looks_like_html(&t) { html_text(&t) } else { t }
    };
    // Verschlüsselte Mails zeigen in der Liste keinen Buchstabensalat.
    if mail_parser::MimeHeaders::is_content_type(m, "multipart", "encrypted")
        || text.contains("-----BEGIN PGP MESSAGE-----")
    {
        return "Verschlüsselte Mail".into();
    }
    let text = tidy_text(&text);
    let mut out = String::new();
    for line in text.lines() {
        let l = line.trim();
        if l.is_empty() || l.starts_with('>') || !l.chars().any(char::is_alphanumeric) {
            continue;
        }
        // Zitat-Einleitung („Am … schrieb …:“) beendet die Vorschau.
        if (l.starts_with("Am ") || l.starts_with("On ")) && l.ends_with(':') {
            break;
        }
        if l == "--" || l == "-- " {
            break;
        }
        if !out.is_empty() {
            out.push(' ');
        }
        out.push_str(l);
        if out.chars().count() > 200 {
            break;
        }
    }
    let collapsed: String = out.split_whitespace().collect::<Vec<_>>().join(" ");
    collapsed.chars().take(180).collect()
}

/// HTML grob in Text: Kopf, Stile, Skripte und Kommentare weg, Blöcke als Zeilen, übrige Marken weg.
/// Zeichen-Codes löst danach [`tidy_text`] auf.
pub(crate) fn html_text(html: &str) -> String {
    let lower = html.to_ascii_lowercase();
    let mut out = String::with_capacity(html.len() / 2);
    let mut i = 0;
    let bytes = html.as_bytes();
    while i < bytes.len() {
        if bytes[i] == b'<' {
            // Inhalt ganzer Bereiche überspringen.
            let mut skipped = false;
            for (open, close) in [
                ("<head", "</head>"),
                ("<style", "</style>"),
                ("<script", "</script>"),
                ("<title", "</title>"),
                ("<!--", "-->"),
            ] {
                if lower[i..].starts_with(open) {
                    i = lower[i..]
                        .find(close)
                        .map(|e| i + e + close.len())
                        .unwrap_or(bytes.len());
                    skipped = true;
                    break;
                }
            }
            if skipped {
                continue;
            }
            let end = lower[i..]
                .find('>')
                .map(|e| i + e + 1)
                .unwrap_or(bytes.len());
            let tag = lower[i + 1..end.saturating_sub(1).max(i + 1)]
                .trim_start_matches('/')
                .split(|c: char| c.is_whitespace() || c == '/' || c == '>')
                .next()
                .unwrap_or("");
            if matches!(
                tag,
                "p" | "div"
                    | "br"
                    | "tr"
                    | "td"
                    | "li"
                    | "h1"
                    | "h2"
                    | "h3"
                    | "h4"
                    | "h5"
                    | "h6"
                    | "table"
                    | "blockquote"
                    | "section"
                    | "article"
                    | "header"
                    | "footer"
            ) {
                out.push('\n');
            } else {
                out.push(' ');
            }
            i = end;
        } else {
            let next = lower[i..].find('<').map(|e| i + e).unwrap_or(bytes.len());
            out.push_str(&html[i..next]);
            i = next;
        }
    }
    out
}

/// Ob eine gespeicherte Vorschau noch Reste aus Newslettern enthält (CSS, &zwnj;, unsichtbare Zeichen).
pub(crate) fn preview_needs_tidy(s: &str) -> bool {
    s.contains('{')
        || s.contains('&')
        || s.contains('[')
        || s.contains("http")
        || s.chars().any(invisible)
}

/// Vorschau für die Liste aufräumen, auch für schon gespeicherte: wie im Leitstand nur lesbarer Text.
/// Text, der in Wahrheit HTML ist („<html xmlns=…“, „<!DOCTYPE …“).
pub(crate) fn looks_like_html(s: &str) -> bool {
    let t = s.trim_start().get(..200.min(s.trim_start().len())).unwrap_or("").to_ascii_lowercase();
    t.starts_with("<html") || t.starts_with("<!doctype") || t.starts_with("<?xml") || t.starts_with("<head") || t.starts_with("<body")
        || (t.starts_with('<') && (t.contains("<table") || t.contains("<div") || t.contains("xmlns")))
}

pub(crate) fn tidy_preview(s: &str) -> String {
    if looks_like_html(s) {
        return tidy_text(&html_text(s)).split_whitespace().collect::<Vec<_>>().join(" ");
    }
    if !preview_needs_tidy(s) {
        return s.to_string();
    }
    tidy_text(s)
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

/// Zeichen, die man nicht sieht, die Newsletter aber massenhaft in den Vorspann stopfen.
fn invisible(c: char) -> bool {
    matches!(c, '\u{00AD}' | '\u{034F}' | '\u{200B}'..='\u{200F}' | '\u{2060}'..='\u{2064}' | '\u{FEFF}' | '\u{180E}')
}

/// Text ohne HTML-Reste: Zeichen-Codes („&zwnj;“, „&#8203;“) auflösen, unsichtbare Zeichen, CSS-Blöcke,
/// Bild-Beschriftungen in eckigen Klammern („[Logo]“) und nackte Links entfernen.
fn tidy_text(text: &str) -> String {
    let decoded = if text.contains('&') {
        html_escape::decode_html_entities(text).into_owned()
    } else {
        text.to_string()
    };
    let mut s: String = decoded
        .chars()
        .filter(|c| !invisible(*c))
        .map(|c| if c == '\u{00A0}' { ' ' } else { c })
        .collect();
    // Abgeschnittene Zeichen-Codes am Ende („&#8“) und übrig gebliebene wie „&zwnj“ ohne Semikolon.
    s = strip_entity_rests(&s);
    s = strip_css(&s);
    s = strip_brackets_and_links(&s);
    s
}

fn strip_entity_rests(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut rest = s;
    while let Some(i) = rest.find('&') {
        out.push_str(&rest[..i]);
        let tail = &rest[i + 1..];
        let word: usize = tail
            .char_indices()
            .take_while(|(_, c)| c.is_ascii_alphanumeric() || *c == '#')
            .map(|(i, c)| i + c.len_utf8())
            .last()
            .unwrap_or(0);
        if word > 0 && (tail.starts_with('#') || word >= 3) {
            rest = tail[word..].strip_prefix(';').unwrap_or(&tail[word..]);
        } else {
            out.push('&');
            rest = tail;
        }
    }
    out.push_str(rest);
    out
}

/// CSS aus Newslettern („@media only screen … { .x { width:100% } }“) samt Selektor davor entfernen.
fn strip_css(s: &str) -> String {
    if !s.contains('{') {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    let mut depth = 0usize;
    for c in s.chars() {
        match c {
            '{' => {
                if depth == 0 {
                    // Der Selektor steht vor der Klammer: bis zum letzten Zeilenende oder Blockende zurück.
                    let cut = out.rfind(['\n', '}']).map(|i| i + 1).unwrap_or(0);
                    out.truncate(cut);
                }
                depth += 1;
            }
            '}' => {
                depth = depth.saturating_sub(1);
                if depth == 0 {
                    out.push('\n');
                }
            }
            _ if depth == 0 => out.push(c),
            _ => {}
        }
    }
    out
}

fn strip_brackets_and_links(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut rest = s;
    // „[Logo]“, „[image: Banner]“: kurze Klammern sind Bild-Beschriftungen.
    while let Some(i) = rest.find('[') {
        match rest[i..].find(']') {
            Some(j) if j < 60 && !rest[i..i + j].contains('\n') => {
                out.push_str(&rest[..i]);
                rest = &rest[i + j + 1..];
            }
            _ => {
                out.push_str(&rest[..=i]);
                rest = &rest[i + 1..];
            }
        }
    }
    out.push_str(rest);
    if !out.contains("http") && !out.contains('<') {
        return out;
    }
    out.split_inclusive(char::is_whitespace)
        .filter(|w| {
            let t = w.trim().trim_matches(['<', '>', '(', ')']);
            !(t.starts_with("http://") || t.starts_with("https://") || t.starts_with("www."))
        })
        .collect::<String>()
        .replace("<>", "")
        .replace("()", "")
}

pub(crate) struct Rendered {
    pub html_document: String,
    pub plain_text: String,
    pub remote_blocked: bool,
    /// Die Mail enthält Bilder aus dem Internet, und sie durften geladen werden.
    pub remote_loaded: bool,
    pub to: Vec<String>,
    pub cc: Vec<String>,
    pub attachments: Vec<Attachment>,
}

const FONT_STACK: &str =
    "'Segoe UI Variable Text','Segoe UI',-apple-system,BlinkMacSystemFont,'Helvetica Neue',Arial,sans-serif";

/// Baut das komplette HTML-Dokument für den Lesebereich.
pub(crate) fn render(
    raw: &[u8],
    colors: &ThemeColors,
    typo: &ThemeTypography,
    dark: bool,
    allow_images: bool,
) -> Rendered {
    let Some(m) = parse(raw) else {
        return Rendered {
            html_document: wrap_document(
                "<p>Diese Nachricht konnte nicht gelesen werden.</p>",
                colors,
                typo,
                false,
                dark,
                false,
            ),
            plain_text: String::new(),
            remote_blocked: false,
            remote_loaded: false,
            to: vec![],
            cc: vec![],
            attachments: vec![],
        };
    };
    let plain_text = m.body_text(0).map(|t| t.into_owned()).unwrap_or_default();
    let real_html = m
        .html_part(0)
        .map(|p| matches!(p.body, PartType::Html(_)))
        .unwrap_or(false);

    let (body, is_html, remote_blocked) = if real_html {
        let mut html = m.body_html(0).map(|t| t.into_owned()).unwrap_or_default();
        html = inline_cid_images(&m, html);
        let lower = html.to_lowercase();
        let remote = lower.contains("src=\"http")
            || lower.contains("src='http")
            || lower.contains("src=http")
            || lower.contains("url(http")
            || lower.contains("url('http")
            || lower.contains("url(\"http");
        (html, true, remote)
    } else {
        (text_to_html(&plain_text), false, false)
    };

    let attachments = visible_attachments(&m)
        .map(|p| Attachment {
            name: p.attachment_name().unwrap_or("Anhang").to_string(),
            mime_type: p
                .content_type()
                .map(|c| format!("{}/{}", c.ctype(), c.subtype().unwrap_or("")))
                .unwrap_or_default(),
            size_label: crate::format::size(p.contents().len() as u64),
        })
        .collect();

    let fmt = |v: Vec<(String, String)>| v.into_iter().map(|(n, e)| display_addr(&n, &e)).collect();
    Rendered {
        html_document: wrap_document(&body, colors, typo, is_html, dark, allow_images),
        plain_text,
        remote_blocked: remote_blocked && !allow_images,
        remote_loaded: remote_blocked && allow_images,
        to: fmt(addr_list(m.to())),
        cc: fmt(addr_list(m.cc())),
        attachments,
    }
}

fn visible_attachments<'a>(
    m: &'a Message<'a>,
) -> impl Iterator<Item = &'a mail_parser::MessagePart<'a>> {
    m.attachments()
        .filter(|p| p.content_id().is_none() || p.attachment_name().is_some())
}

/// Name und Inhalt des n-ten sichtbaren Anhangs (gleiche Reihenfolge wie in [`render`]).
pub(crate) fn attachment(raw: &[u8], index: usize) -> Option<(String, Vec<u8>)> {
    let m = parse(raw)?;
    let part = visible_attachments(&m).nth(index)?;
    Some((
        part.attachment_name().unwrap_or("Anhang").to_string(),
        part.contents().to_vec(),
    ))
}

/// Namen und Größen der sichtbaren Anhänge (gleiche Reihenfolge wie in [`render`]).
pub(crate) fn attachment_list(raw: &[u8]) -> Vec<(String, u64)> {
    let Some(m) = parse(raw) else { return vec![] };
    visible_attachments(&m)
        .map(|p| {
            (
                p.attachment_name().unwrap_or("Anhang").to_string(),
                p.contents().len() as u64,
            )
        })
        .collect()
}

/// Ein Anhang für die Übersicht aller Anhänge.
pub(crate) struct ListedAttachment {
    /// Stelle unter den sichtbaren Anhängen der Mail (wie in [`attachment`]).
    pub index: usize,
    pub name: String,
    pub mime_type: String,
    pub size: u64,
}

/// Die Anhänge einer Mail für die Übersicht. Bilder, die nur im Text der Mail stecken
/// (Logos in Signaturen), bleiben draußen.
pub(crate) fn overview_attachments(raw: &[u8]) -> Vec<ListedAttachment> {
    let Some(m) = parse(raw) else { return vec![] };
    visible_attachments(&m)
        .enumerate()
        .filter_map(|(index, p)| {
            let mime_type = p
                .content_type()
                .map(|c| format!("{}/{}", c.ctype(), c.subtype().unwrap_or("")).to_lowercase())
                .unwrap_or_default();
            if p.content_id().is_some() && mime_type.starts_with("image/") {
                return None;
            }
            Some(ListedAttachment {
                index,
                name: p.attachment_name().unwrap_or("Anhang").to_string(),
                mime_type,
                size: p.contents().len() as u64,
            })
        })
        .collect()
}

fn inline_cid_images(m: &Message<'_>, mut html: String) -> String {
    for part in m.parts.iter() {
        if let Some(cid) = part.content_id() {
            let cid = cid.trim_matches(|c| c == '<' || c == '>');
            let needle = format!("cid:{cid}");
            if html.contains(&needle) {
                let ct = part
                    .content_type()
                    .map(|c| format!("{}/{}", c.ctype(), c.subtype().unwrap_or("octet-stream")))
                    .unwrap_or_else(|| "application/octet-stream".into());
                let data = base64::engine::general_purpose::STANDARD.encode(part.contents());
                html = html.replace(&needle, &format!("data:{ct};base64,{data}"));
            }
        }
    }
    html
}

fn text_to_html(text: &str) -> String {
    // Zitierter Verlauf und Signatur liegen eingeklappt hinter „···“ (ein Tipp klappt sie auf),
    // aber nur, wenn davor eigener Text steht.
    let lines: Vec<&str> = text.lines().collect();
    let fold_at = lines.iter().position(|line| {
        let l = line.trim();
        l == "--"
            || l == "-- "
            || line.trim_start().starts_with('>')
            || ((l.starts_with("Am ") || l.starts_with("On ")) && l.ends_with(':'))
            || l.starts_with("-----Original")
            || l.starts_with("----- Original")
            || l.starts_with("-----Ursprüngliche")
    });
    let fold_at = fold_at.filter(|&i| lines[..i].iter().any(|l| !l.trim().is_empty()));
    let mut out = String::from("<div class=\"m42-text\">");
    let mut in_quote = false;
    for (i, line) in lines.iter().enumerate() {
        if Some(i) == fold_at {
            if in_quote {
                out.push_str("</blockquote>");
                in_quote = false;
            }
            out.push_str(&format!("<details class=\"m42-more\">{}", fold_summary("Früheren Verlauf anzeigen")));
        }
        let quoted = line.trim_start().starts_with('>');
        if quoted && !in_quote {
            out.push_str("<blockquote>");
            in_quote = true;
        } else if !quoted && in_quote {
            out.push_str("</blockquote>");
            in_quote = false;
        }
        let content = if quoted {
            line.trim_start().trim_start_matches('>').trim_start()
        } else {
            line
        };
        out.push_str(&linkify(&html_escape::encode_text(content)));
        out.push('\n');
    }
    if in_quote {
        out.push_str("</blockquote>");
    }
    if fold_at.is_some() {
        out.push_str("</details>");
    }
    out.push_str("</div>");
    out
}

/// Aufgeräumte Ansicht einer Antwortkette (leer, wenn die Mail keinen Verlauf hat).
pub(crate) fn clean_document(
    plain: &str,
    forward: bool,
    colors: &ThemeColors,
    typo: &ThemeTypography,
    dark: bool,
) -> String {
    match crate::clean::split_keeping_links(plain) {
        Some(c) => wrap_document(
            &crate::clean::to_html(&c, forward, linkify),
            colors,
            typo,
            false,
            dark,
            false,
        ),
        None => String::new(),
    }
}

/// Aufklapp-Knopf mit Text statt „···“ (Kai 31.12.2026): zu „… anzeigen ⌄“, offen „Ausblenden ⌃“.
pub(crate) fn fold_summary(label: &str) -> String {
    format!(
        "<summary><span class=\"m42-c\">{}<span class=\"m42-v\">▼</span></span><span class=\"m42-o\">Ausblenden<span class=\"m42-v\">▲</span></span></summary>",
        html_escape::encode_text(label)
    )
}

fn linkify(escaped: &str) -> String {
    let mut out = String::with_capacity(escaped.len());
    for (i, word) in escaped.split(' ').enumerate() {
        if i > 0 {
            out.push(' ');
        }
        if word.starts_with("https://") || word.starts_with("http://") {
            out.push_str(&format!("<a href=\"{word}\">{word}</a>"));
        } else {
            out.push_str(word);
        }
    }
    out
}

fn css_color(hex: &str) -> String {
    // #AARRGGBB → rgba(), #RRGGBB bleibt.
    if hex.len() == 9 {
        let p = |i: usize| u8::from_str_radix(&hex[i..i + 2], 16).unwrap_or(0);
        format!(
            "rgba({},{},{},{:.3})",
            p(3),
            p(5),
            p(7),
            p(1) as f64 / 255.0
        )
    } else {
        hex.to_string()
    }
}

fn wrap_document(
    body: &str,
    c: &ThemeColors,
    t: &ThemeTypography,
    is_html: bool,
    dark: bool,
    allow_images: bool,
) -> String {
    // Freigegebene Bilder kommen nur verschlüsselt (https); Skripte und alles andere bleiben gesperrt.
    let img_src = if allow_images {
        // Auch http: Signaturen (Fotos, Firmenlogos) hängen oft noch an unverschlüsselten Adressen.
        "data: https: http:"
    } else {
        "data:"
    };
    let font = if t.font_family.trim().is_empty() {
        FONT_STACK.to_string()
    } else {
        format!("'{}',{}", t.font_family.replace('\'', ""), FONT_STACK)
    };
    // HTML-Mails sind für weißen Hintergrund gestaltet. Im Dark Mode werden sie
    // behutsam umgekehrt (Bilder bleiben, wie sie sind).
    let html_mail_css = if is_html && dark {
        "html{background:#fff;filter:invert(.9) hue-rotate(180deg);} body{background:#fff;color:#111;} \
         img,video,picture,[style*=\"background-image\"]{filter:invert(1) hue-rotate(180deg);}"
            .to_string()
    } else if is_html {
        "html,body{background:#fff;color-scheme:light;}".to_string()
    } else {
        String::new()
    };
    // HTML-Mails bringen ihr eigenes Layout mit: kleinere Grundschrift wie in anderen Mailprogrammen,
    // schmaler Rand und Tabellen in Originalbreite (zu breite Mails verkleinert die Oberfläche als Ganzes).
    let (size, line, pad, tables) = if is_html {
        ("14.5".to_string(), "1.4", "4px 14px 32px 14px", "")
    } else {
        (
            t.reading.to_string(),
            "1.55",
            "4px 22px 48px 22px",
            "table{max-width:100%;}",
        )
    };
    format!(
        r#"<!DOCTYPE html>
<html><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src {img_src}; style-src 'unsafe-inline'; font-src data:;">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
html,body{{margin:0;padding:0;background:{bg};color:{fg};}}
body{{font-family:{font};font-size:{size}px;line-height:{line};-webkit-font-smoothing:antialiased;word-wrap:break-word;}}
.m42-wrap{{padding:{pad};max-width:860px;}}
.m42-text{{white-space:pre-wrap;}}
a{{color:{accent};}}
blockquote{{margin:6px 0;padding-left:12px;border-left:3px solid {sep};color:{fg2};}}
img{{max-width:100%;height:auto;}}
details.m42-more{{margin-top:6px;}}
details.m42-more>summary{{list-style:none;display:inline-block;padding:7px 14px;border-radius:18px;border:1px solid {sep};color:{accent};font-size:15px;line-height:20px;font-weight:500;cursor:pointer;user-select:none;}}
details.m42-more>summary .m42-v{{display:inline-block;margin-left:6px;font-size:12px;transform:translateY(-1px);}}
details.m42-more[open]>summary .m42-c,details.m42-more:not([open])>summary .m42-o{{display:none;}}
details.m42-more>summary::-webkit-details-marker{{display:none;}}
details.m42-more[open]>summary{{margin-bottom:8px;}}
details.m42-thread>summary{{font-size:14px;}}
.m42-sig{{color:{fg2};font-size:0.9em;margin-bottom:14px;}}
.m42-msg{{border-top:1px solid {sep};padding:12px 0 4px 0;}}
.m42-msg-h{{color:{fg2};font-size:0.86em;margin-bottom:6px;}}
.m42-msg-h b{{color:{fg};font-weight:600;}}
.m42-fwd{{margin:14px 0 8px 0;padding:12px 14px;border-radius:14px;border:1px solid {sep};}}
.m42-fwd>.m42-msg-h{{margin-bottom:8px;}}
pre,tt,code{{white-space:pre-wrap;word-break:break-word;}}
{tables}
{html_mail_css}
</style></head>
<body><div class="m42-wrap">{body}</div></body></html>"#,
        bg = css_color(&c.background),
        fg = css_color(&c.text_primary),
        fg2 = css_color(&c.text_secondary),
        sep = css_color(&c.separator),
        accent = css_color(&c.link),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    const RAW: &[u8] = b"From: Anna Schmidt <anna@example.com>\r\n\
To: Kai <kai@example.com>\r\n\
Subject: Rechnung 2026-114\r\n\
Date: Mon, 30 Nov 2026 09:12:00 +0100\r\n\
Message-ID: <abc@example.com>\r\n\
List-Unsubscribe: <mailto:off@example.com>\r\n\
Content-Type: text/plain; charset=utf-8\r\n\
\r\n\
Hallo Kai,\r\n\
anbei die Rechnung.\r\n\
\r\n\
> alte Nachricht\r\n";

    #[test]
    fn quotes_and_signature_are_folded() {
        let h = text_to_html("Hallo Kai,\nanbei.\n-- \nAnna\n\nAm 1.12. schrieb Kai:\n> alt");
        let at = h.find("<details class=\"m42-more\">").unwrap();
        assert!(h[..at].contains("anbei."));
        assert!(h[at..].contains("Anna") && h[at..].contains("<blockquote>alt"));
        assert!(h.ends_with("alt\n</blockquote></details></div>"));
        // Nur ein Zitat ohne eigenen Text: nichts einklappen.
        assert!(!text_to_html("> nur zitiert").contains("details"));
    }

    #[test]
    fn previews_are_clean_text() {
        let raw = b"From: Shop <news@shop.example>\r\nSubject: Angebot\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n@media only screen and (max-width:600px) { .x { width:100% !important } }\r\n&zwnj; &nbsp; &#8203;&zwnj;\r\n[Shop Logo]\r\nHallo Kai, unser Winterverkauf startet &amp; endet bald. https://shop.example/x?y=1\r\n";
        let p = summarize(raw, 0);
        assert_eq!(
            p.preview,
            "Hallo Kai, unser Winterverkauf startet & endet bald."
        );
        assert_eq!(
            tidy_preview("Vorspann &zwnj;&nbsp;&zwnj; \u{034F}Text &#8"),
            "Vorspann Text"
        );
        assert_eq!(tidy_preview("Müller & Söhne"), "Müller & Söhne");
        let html = b"From: a@b.example\r\nSubject: x\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<html><head><title>T</title><style>p{color:red}</style></head><body><h1>Sicherheitstechnik</h1><p>Die Woche &amp; mehr</p><!-- x --><img alt=\"Logo\" src=\"x\"></body></html>";
        assert_eq!(
            summarize(html, 0).preview,
            "Sicherheitstechnik Die Woche & mehr"
        );
    }

    #[test]
    fn summarize_reads_headers() {
        let p = summarize(RAW, 0);
        assert_eq!(p.from_name, "Anna Schmidt");
        assert_eq!(p.from_email, "anna@example.com");
        assert_eq!(p.subject, "Rechnung 2026-114");
        assert_eq!(p.preview, "Hallo Kai, anbei die Rechnung.");
        assert!(p.is_invoice);
        assert!(p.is_newsletter);
        assert_eq!(p.to_emails, vec!["kai@example.com"]);
        assert!(p.date > 0);
    }

    #[test]
    fn render_blocks_scripts_and_remote_images() {
        let raw = b"From: a@b.de\r\nSubject: x\r\nContent-Type: text/html\r\n\r\n<p>Hi<img src=\"https://tracker.example/p.gif\"></p>";
        let r = render(
            raw,
            &crate::theme::light_colors(),
            &crate::theme::build_theme(&Default::default(), false).typography,
            false,
            false,
        );
        assert!(r.remote_blocked);
        assert!(r
            .html_document
            .contains("default-src 'none'; img-src data:;"));
        let allowed = render(
            raw,
            &crate::theme::light_colors(),
            &crate::theme::build_theme(&Default::default(), false).typography,
            false,
            true,
        );
        assert!(!allowed.remote_blocked && allowed.remote_loaded);
        assert!(allowed
            .html_document
            .contains("img-src data: https: http:;"));
        assert!(allowed.html_document.contains("default-src 'none'"));
    }
}

/// Lesbarer Text einer Mail fürs Zitat beim Antworten und Weiterleiten, mit den Zeilen wie im Original
/// (Kai 14.12.2026: „DankeMit freundlichen“, „Andreas KlugSicherheitstechnik Klug“). Bei reinen HTML-Mails
/// macht der Text-Umbau der Bibliothek aus `<div>`-Zeilen eine Zeile; darum hier selbst umbauen.
pub(crate) fn quote_text(m: &Message) -> String {
    let html_only = m
        .text_body
        .first()
        .and_then(|&i| m.parts.get(i as usize))
        .map(|p| matches!(p.body, PartType::Html(_)))
        .unwrap_or(true);
    let text = if html_only {
        m.body_html(0).map(|h| html_lines(&h)).unwrap_or_default()
    } else {
        let t = m.body_text(0).map(|t| t.into_owned()).unwrap_or_default();
        if looks_like_html(&t) { html_lines(&t) } else { t }
    };
    text.replace("\r\n", "\n").trim_matches('\n').to_string()
}

/// HTML in Zeilen: Leerraum im Quelltext zählt als ein Leerzeichen, `<br>` ist immer ein Umbruch,
/// Blöcke (`<div>`, `<p>`, …) beginnen und enden auf einer neuen Zeile, ohne leere Zeilen zu stapeln.
pub(crate) fn html_lines(html: &str) -> String {
    let lower = html.to_ascii_lowercase();
    let bytes = html.as_bytes();
    let mut out = String::with_capacity(html.len() / 2);
    let line_open = |out: &String| out.rsplit('\n').next().is_some_and(|l| !l.trim().is_empty());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'<' {
            let mut skipped = false;
            for (open, close) in [
                ("<head", "</head>"),
                ("<style", "</style>"),
                ("<script", "</script>"),
                ("<title", "</title>"),
                ("<!--", "-->"),
            ] {
                if lower[i..].starts_with(open) {
                    i = lower[i..].find(close).map(|e| i + e + close.len()).unwrap_or(bytes.len());
                    skipped = true;
                    break;
                }
            }
            if skipped {
                continue;
            }
            let end = lower[i..].find('>').map(|e| i + e + 1).unwrap_or(bytes.len());
            let tag = lower[i + 1..end.saturating_sub(1).max(i + 1)]
                .trim_start_matches('/')
                .split(|c: char| c.is_whitespace() || c == '/' || c == '>')
                .next()
                .unwrap_or("");
            match tag {
                "br" => out.push('\n'),
                "p" | "div" | "tr" | "li" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "table" | "blockquote"
                | "section" | "article" | "header" | "footer" | "ul" | "ol" | "hr" | "pre" => {
                    if line_open(&out) {
                        out.push('\n');
                    }
                }
                "td" | "th" => out.push(' '),
                _ => {}
            }
            i = end;
        } else {
            let next = lower[i..].find('<').map(|e| i + e).unwrap_or(bytes.len());
            let mut space = false;
            for c in html[i..next].chars() {
                if c.is_whitespace() {
                    space = true;
                } else {
                    if space && line_open(&out) {
                        out.push(' ');
                    }
                    space = false;
                    out.push(c);
                }
            }
            if space && line_open(&out) {
                out.push(' ');
            }
            i = next;
        }
    }
    let decoded = html_escape::decode_html_entities(&out).into_owned();
    let mut lines: Vec<String> = vec![];
    for l in decoded.lines() {
        let l: String = l.chars().filter(|c| !invisible(*c)).map(|c| if c == '\u{00A0}' { ' ' } else { c }).collect();
        let l = l.trim().to_string();
        // Höchstens eine leere Zeile hintereinander.
        if l.is_empty() && lines.last().is_none_or(|p| p.is_empty()) {
            continue;
        }
        lines.push(l);
    }
    lines.join("\n").trim().to_string()
}

#[cfg(test)]
mod quote_tests {
    use super::*;

    #[test]
    fn div_lines_stay_lines() {
        let h = "<html><body><div>Danke</div><div><br></div><div>Mit freundlichen Grüßen</div>\
                 <div>Andreas Klug</div><div>Sicherheitstechnik Klug</div></body></html>";
        assert_eq!(html_lines(h), "Danke\n\nMit freundlichen Grüßen\nAndreas Klug\nSicherheitstechnik Klug");
    }

    #[test]
    fn outlook_paragraphs_and_source_breaks() {
        let h = "<p class=MsoNormal>Hallo Kai,<o:p></o:p></p>\n<p class=MsoNormal>&nbsp;<o:p></o:p></p>\n\
                 <p class=MsoNormal>das passt\nso.<br>Gru&szlig;</p>";
        assert_eq!(html_lines(h), "Hallo Kai,\n\ndas passt so.\nGruß");
    }

    #[test]
    fn reply_quote_of_html_only_mail_keeps_breaks() {
        let raw = b"From: a@b.de\r\nTo: c@d.de\r\nSubject: x\r\nContent-Type: text/html; charset=utf-8\r\n\r\n\
<div>Danke</div><div>Mit freundlichen Gr&uuml;&szlig;en</div>";
        let m = parse(raw).unwrap();
        assert_eq!(quote_text(&m), "Danke\nMit freundlichen Grüßen");
    }
}
