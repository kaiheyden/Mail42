//! Mails schreiben: Entwurf vorbereiten (neu, antworten, weiterleiten), als MIME bauen, per SMTP senden.
//!
//! Der Mensch schreibt nur seinen eigenen Text. Der bisherige Verlauf wird beim Senden
//! vollständig und in seiner ursprünglichen Form (HTML mit Bildern) darunter gesetzt,
//! so wie man es aus Outlook kennt.

use std::time::Duration;

use lettre::message::header::ContentType;
use lettre::message::{Attachment as MimeAttachment, Mailbox, MultiPart, SinglePart};
use lettre::transport::smtp::authentication::{Credentials, Mechanism};
use lettre::transport::smtp::client::{Tls, TlsParameters};
use lettre::{Message, SmtpTransport, Transport};
use mail_parser::MimeHeaders;

use crate::error::{Mail42Error, Result};
use crate::model::{Draft, DraftAttachment, DraftKind, Security};
use crate::store::AccountRow;
use crate::{format, mime};

/// Mehr schicken die meisten Server ohnehin nicht durch.
const MAX_ATTACHMENT_BYTES: u64 = 25 * 1024 * 1024;

fn invalid(text: impl Into<String>) -> Mail42Error {
    Mail42Error::InvalidInput(text.into())
}

/// „AW: “ bzw. „WG: “ davor, aber nicht doppelt.
fn prefixed(subject: &str, kind: DraftKind) -> String {
    let s = subject.trim();
    let lower = s.to_lowercase();
    let (prefix, known): (&str, &[&str]) = match kind {
        DraftKind::Reply | DraftKind::ReplyAll => ("AW: ", &["aw:", "re:", "antwort:"]),
        DraftKind::Forward => ("WG: ", &["wg:", "fw:", "fwd:"]),
        DraftKind::New | DraftKind::Edit => return s.to_string(),
    };
    if known.iter().any(|k| lower.starts_with(k)) {
        s.to_string()
    } else {
        format!("{prefix}{s}")
    }
}

fn addresses(a: Option<&mail_parser::Address<'_>>) -> Vec<(String, String)> {
    a.map(|a| {
        a.iter()
            .map(|x| {
                (
                    x.name().unwrap_or_default().trim().to_string(),
                    x.address().unwrap_or_default().trim().to_string(),
                )
            })
            .filter(|(_, email)| !email.is_empty())
            .collect()
    })
    .unwrap_or_default()
}

fn join(list: &[(String, String)]) -> String {
    list.iter()
        .map(|(n, e)| mime::display_addr(n, e))
        .collect::<Vec<_>>()
        .join(", ")
}

/// Kennzeichen des Blocks mit dem formatierten eigenen Text, damit ein Entwurf ihn beim Öffnen wiederfindet.
const EDITOR_MARK: &str = "data-mail42-text=\"1\"";

/// Was aus dem Editor kommt, geht als HTML raus: ohne Skripte, Rahmen, Formulare und Ereignis-Attribute.
pub(crate) fn safe_editor_html(html: &str) -> String {
    let mut out = html.to_string();
    for tag in ["script", "style", "iframe", "object", "embed", "form", "input", "button", "textarea", "select", "meta", "link", "base"] {
        loop {
            let lower = out.to_ascii_lowercase();
            let Some(a) = lower.find(&format!("<{tag}")) else { break };
            let close = format!("</{tag}>");
            let end = lower[a..]
                .find(&close)
                .map(|e| a + e + close.len())
                .or_else(|| lower[a..].find('>').map(|e| a + e + 1))
                .unwrap_or(out.len());
            out.replace_range(a..end, "");
        }
    }
    // on…= Attribute und javascript:-Links entfernen.
    let mut clean = String::with_capacity(out.len());
    let mut rest = out.as_str();
    while let Some(i) = rest.to_ascii_lowercase().find(" on") {
        let after = &rest[i + 3..];
        let name_len = after.chars().take_while(|c| c.is_ascii_alphabetic()).count();
        let tail = &after[name_len..];
        if name_len > 0 && tail.trim_start().starts_with('=') && rest[..i].rfind('<') > rest[..i].rfind('>') {
            clean.push_str(&rest[..i]);
            let t = tail.trim_start()[1..].trim_start();
            let skip = match t.chars().next() {
                Some(q @ ('"' | '\'')) => t[1..].find(q).map(|e| e + 2).unwrap_or(t.len()),
                _ => t.find(|c: char| c.is_whitespace() || c == '>').unwrap_or(t.len()),
            };
            rest = &t[skip..];
        } else {
            clean.push_str(&rest[..i + 3]);
            rest = &rest[i + 3..];
        }
    }
    clean.push_str(rest);
    clean.replace("javascript:", "").replace("JavaScript:", "")
}

/// Den formatierten eigenen Text aus einem gespeicherten Entwurf holen (leer, wenn es keinen gibt).
fn editor_html(html: &str) -> String {
    let Some(a) = html.find(EDITOR_MARK) else { return String::new() };
    let Some(start) = html[a..].find('>').map(|e| a + e + 1) else { return String::new() };
    // Bis zum passenden </div>: verschachtelte divs mitzählen.
    let mut depth = 1usize;
    let mut i = start;
    let lower = html.to_ascii_lowercase();
    while i < html.len() {
        let next_open = lower[i..].find("<div").map(|e| i + e);
        let next_close = lower[i..].find("</div>").map(|e| i + e);
        match (next_open, next_close) {
            (Some(o), Some(c)) if o < c => {
                depth += 1;
                i = o + 4;
            }
            (_, Some(c)) => {
                depth -= 1;
                if depth == 0 {
                    return html[start..c].to_string();
                }
                i = c + 6;
            }
            _ => break,
        }
    }
    String::new()
}

/// Leerer Entwurf mit Signatur.
pub(crate) fn new_draft(account_id: i64, signature: &str) -> Draft {
    Draft {
        account_id,
        kind: DraftKind::New,
        original_id: 0,
        to: String::new(),
        cc: String::new(),
        bcc: String::new(),
        subject: String::new(),
        body: body_with_signature(signature),
        attachments: vec![],
        history_label: String::new(),
        history_text: String::new(),
        draft_id: 0,
        body_html: String::new(),
    }
}

fn body_with_signature(signature: &str) -> String {
    let s = signature.trim_end();
    if s.trim().is_empty() {
        String::new()
    } else {
        format!("\n\n{s}")
    }
}

/// Entwurf für Antworten oder Weiterleiten aus der Ursprungsmail vorbereiten.
/// Einen gespeicherten Entwurf nur aus der Nachricht selbst wieder aufmachen (ohne Notizen dieses Geräts).
pub(crate) fn draft_from_message(account_id: i64, message_id: i64, raw: &[u8]) -> Result<Draft> {
    let m =
        mime::parse(raw).ok_or_else(|| invalid("Dieser Entwurf konnte nicht gelesen werden."))?;
    let attachments = mime::attachment_list(raw)
        .into_iter()
        .enumerate()
        .map(|(i, (name, size))| DraftAttachment {
            name,
            path: String::new(),
            original_index: i as i32,
            size_label: format::size(size),
        })
        .collect();
    Ok(Draft {
        account_id,
        kind: DraftKind::Edit,
        original_id: message_id,
        to: join(&addresses(m.to())),
        cc: join(&addresses(m.cc())),
        bcc: join(&addresses(m.bcc())),
        subject: m.subject().unwrap_or_default().to_string(),
        body: {
            // Entwürfe aus anderen Programmen haben oft nur HTML: dann daraus den Text holen (Kai 10.12.2026:
            // Entwurf war in der Liste mit Text, beim Öffnen leer).
            let t = m.body_text(0).map(|t| t.into_owned()).unwrap_or_default();
            if t.trim().is_empty() || t.trim_start().starts_with('<') {
                m.body_html(0)
                    .map(|h| crate::mime::html_lines(&h))
                    .filter(|h| !h.is_empty())
                    .unwrap_or(t)
            } else {
                t
            }
        },
        attachments,
        history_label: String::new(),
        history_text: String::new(),
        draft_id: message_id,
        // Mit der Formatierungsleiste geschriebene Entwürfe tragen ihr HTML in einem markierten Block.
        body_html: m.body_html(0).map(|h| editor_html(&h)).unwrap_or_default(),
    })
}

pub(crate) fn derived_draft(
    account: &AccountRow,
    own: &std::collections::HashSet<String>,
    original_id: i64,
    raw: &[u8],
    kind: DraftKind,
    signature: &str,
) -> Result<Draft> {
    let m = mime::parse(raw).ok_or_else(|| invalid("Diese Mail konnte nicht gelesen werden."))?;
    let from = addresses(m.from());
    let reply_to = addresses(m.reply_to());
    let is_own = |email: &str| {
        own.contains(&email.to_lowercase()) || email.eq_ignore_ascii_case(&account.email)
    };

    let mut to: Vec<(String, String)> = vec![];
    let mut cc: Vec<(String, String)> = vec![];
    if matches!(kind, DraftKind::Reply | DraftKind::ReplyAll) {
        let sender = if reply_to.is_empty() {
            from.clone()
        } else {
            reply_to
        };
        // Nur eine Mail DIESES Kontos (z. B. aus „Gesendet“) geht wieder an ihre Empfänger. Kam sie von einem
        // anderen eigenen Konto (Kai 31.12.2026: Klug an Gmail), geht die Antwort an dieses Konto zurück.
        let this_account = |email: &str| same_mailbox(email, &account.email);
        if sender.iter().all(|(_, e)| this_account(e)) {
            // Antwort auf eine eigene Mail geht wieder an deren Empfänger.
            to = addresses(m.to());
        } else {
            to = sender;
        }
        if kind == DraftKind::ReplyAll {
            let mut seen: Vec<String> = to.iter().map(|(_, e)| e.to_lowercase()).collect();
            let mut add = |list: Vec<(String, String)>, into: &mut Vec<(String, String)>| {
                for (n, e) in list {
                    let key = e.to_lowercase();
                    if !is_own(&e) && !seen.contains(&key) {
                        seen.push(key);
                        into.push((n, e));
                    }
                }
            };
            let others = addresses(m.to());
            if to.iter().all(|(_, e)| this_account(e)) {
                add(others, &mut to);
            } else {
                add(others, &mut cc);
            }
            add(addresses(m.cc()), &mut cc);
        }
    }

    let attachments = if kind == DraftKind::Forward {
        mime::attachment_list(raw)
            .into_iter()
            .enumerate()
            .map(|(i, (name, size))| DraftAttachment {
                name,
                path: String::new(),
                original_index: i as i32,
                size_label: format::size(size),
            })
            .collect()
    } else {
        vec![]
    };

    let sender = from
        .first()
        .map(|(n, e)| if n.is_empty() { e.clone() } else { n.clone() })
        .unwrap_or_else(|| "Unbekannt".into());
    let date = m.date().map(|d| d.to_timestamp()).unwrap_or(0);
    Ok(Draft {
        account_id: account.id,
        kind,
        original_id,
        to: join(&to),
        cc: join(&cc),
        bcc: String::new(),
        subject: prefixed(m.subject().unwrap_or_default(), kind),
        body: body_with_signature(signature),
        attachments,
        history_label: if date > 0 {
            format!("{sender} schrieb am {}", format::long_date(date))
        } else {
            format!("{sender} schrieb")
        },
        history_text: crate::mime::quote_text(&m),
        draft_id: 0,
        body_html: String::new(),
    })
}

/// Empfängerfeld lesen. Komma und Semikolon trennen.
fn mailboxes(field: &str, label: &str) -> Result<Vec<Mailbox>> {
    let mut out = vec![];
    for part in split_recipients(field) {
        let bad = || invalid(format!("Im Feld „{label}“ stimmt diese Adresse nicht: {part}"));
        let mb: Mailbox = match part.parse() {
            Ok(mb) => mb,
            // „Wüstenhagen, Lara <lara@…>“ ohne Anführungszeichen (Outlook-Schreibweise):
            // Name und Adresse getrennt nehmen, der Name wird beim Senden richtig gesetzt.
            Err(_) => match (part.rfind('<'), part.rfind('>')) {
                (Some(a), Some(b)) if a < b => {
                    let name = part[..a].trim().trim_matches('"').trim().to_string();
                    let email = part[a + 1..b].trim().parse().map_err(|_| bad())?;
                    Mailbox::new((!name.is_empty()).then_some(name), email)
                }
                _ => return Err(bad()),
            },
        };
        out.push(mb);
    }
    Ok(out)
}

/// Trennt an Komma und Semikolon, aber nicht innerhalb von Anführungszeichen („Müller, Anna“).
fn split_recipients(field: &str) -> Vec<String> {
    let mut out = vec![];
    let mut current = String::new();
    let mut quoted = false;
    for c in field.chars() {
        match c {
            '"' => {
                quoted = !quoted;
                current.push(c);
            }
            ',' | ';' | '\n' if !quoted => {
                if !current.trim().is_empty() {
                    out.push(current.trim().to_string());
                }
                current.clear();
            }
            _ => current.push(c),
        }
    }
    if !current.trim().is_empty() {
        out.push(current.trim().to_string());
    }
    // „Nachname, Vorname <adresse>“: Teile ohne @ gehören zum nächsten Empfänger.
    let mut merged: Vec<String> = vec![];
    let mut carry = String::new();
    for part in out {
        if part.contains('@') {
            merged.push(if carry.is_empty() { part } else { format!("{carry}, {part}") });
            carry.clear();
        } else if carry.is_empty() {
            carry = part;
        } else {
            carry = format!("{carry}, {part}");
        }
    }
    if !carry.is_empty() {
        merged.push(carry);
    }
    merged
}

pub(crate) fn escape(text: &str) -> String {
    html_escape::encode_text(text).into_owned()
}

fn text_as_html(text: &str) -> String {
    escape(text.trim_end())
        .replace("\r\n", "\n")
        .replace('\n', "<br>\n")
}

/// Inhalt zwischen `<body …>` und `</body>`, falls vorhanden.
fn body_inner(html: &str) -> &str {
    let lower = html.to_ascii_lowercase();
    let start = lower
        .find("<body")
        .and_then(|i| lower[i..].find('>').map(|j| i + j + 1))
        .unwrap_or(0);
    let end = lower
        .rfind("</body>")
        .filter(|e| *e >= start)
        .unwrap_or(html.len());
    &html[start..end]
}

fn mime_type(name: &str) -> ContentType {
    let ext = name.rsplit('.').next().unwrap_or("").to_lowercase();
    let t = match ext.as_str() {
        "pdf" => "application/pdf",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "txt" | "log" => "text/plain; charset=utf-8",
        "csv" => "text/csv; charset=utf-8",
        "html" | "htm" => "text/html; charset=utf-8",
        "zip" => "application/zip",
        "doc" => "application/msword",
        "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xls" => "application/vnd.ms-excel",
        "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "ppt" => "application/vnd.ms-powerpoint",
        "pptx" => "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "ics" => "text/calendar; charset=utf-8",
        "eml" => "message/rfc822",
        _ => "application/octet-stream",
    };
    ContentType::parse(t).unwrap_or(ContentType::TEXT_PLAIN)
}

/// Die fertige Mail samt dem, was man danach noch wissen muss.
pub(crate) struct Built {
    pub message: Message,
    /// Namen der Empfänger für die Erfolgsmeldung.
    pub recipients: Vec<String>,
}

/// Baut aus dem Entwurf die fertige Mail. `original` ist die Ursprungsmail (roh), wenn es eine gibt.
/// `as_draft`: zum Speichern als Entwurf. Dann darf der Empfänger noch fehlen.
pub(crate) fn build(
    account: &AccountRow,
    draft: &Draft,
    original: Option<&[u8]>,
    as_draft: bool,
) -> Result<Built> {
    let to = mailboxes(&draft.to, "An")?;
    let cc = mailboxes(&draft.cc, "Kopie")?;
    let bcc = mailboxes(&draft.bcc, "Blindkopie")?;
    let nobody = to.is_empty() && cc.is_empty() && bcc.is_empty();
    if nobody && !as_draft {
        return Err(invalid("Es fehlt ein Empfänger."));
    }
    let from_address: lettre::Address = account.email.parse().map_err(|_| {
        invalid(format!(
            "Die Adresse des Kontos stimmt nicht: {}",
            account.email
        ))
    })?;
    let from_name = if account.name.trim().is_empty() || account.name.contains('@') {
        None
    } else {
        Some(account.name.trim().to_string())
    };
    let recipients = to
        .iter()
        .chain(cc.iter())
        .chain(bcc.iter())
        .map(|m| m.name.clone().unwrap_or_else(|| m.email.to_string()))
        .collect();

    let mut builder = Message::builder()
        .from(Mailbox::new(from_name, from_address.clone()))
        .message_id(None)
        .subject(draft.subject.trim());
    if nobody {
        // Ein Entwurf ohne Empfänger: Der Umschlag braucht trotzdem eine Adresse, verschickt wird er nie.
        let envelope =
            lettre::address::Envelope::new(Some(from_address.clone()), vec![from_address.clone()])
                .map_err(|e| invalid(format!("Der Entwurf lässt sich so nicht bauen: {e}")))?;
        builder = builder.envelope(envelope);
    }
    for m in to {
        builder = builder.to(m);
    }
    for m in cc {
        builder = builder.cc(m);
    }
    for m in bcc {
        builder = builder.bcc(m);
    }

    let mut plain = draft.body.replace("\r\n", "\n").trim_end().to_string();
    let mut html = if draft.body_html.trim().is_empty() {
        format!(
            "<div style=\"font-family:'Segoe UI',Calibri,Arial,sans-serif;font-size:11pt\">{}</div>",
            text_as_html(&draft.body)
        )
    } else {
        // Kai 13.12.2026: formatierter Text aus dem Editor (Schrift, fett, Links, Listen, Farbe).
        format!(
            "<div {EDITOR_MARK} style=\"font-family:'Segoe UI',Calibri,Arial,sans-serif;font-size:11pt\">{}</div>",
            safe_editor_html(&draft.body_html)
        )
    };
    let mut inline: Vec<SinglePart> = vec![];
    let mut files: Vec<SinglePart> = vec![];
    let mut total: u64 = 0;

    // Ein wieder geöffneter Entwurf (`Edit`) trägt seinen Verlauf schon im Text.
    let parsed = if draft.kind == DraftKind::Edit {
        None
    } else {
        original.and_then(mime::parse)
    };
    if let Some(m) = &parsed {
        // Antwort gehört in denselben Verlauf.
        if matches!(draft.kind, DraftKind::Reply | DraftKind::ReplyAll) {
            if let Some(id) = m.message_id() {
                let id = format!("<{}>", id.trim_matches(|c| c == '<' || c == '>'));
                let mut refs: Vec<String> = m
                    .references()
                    .as_text_list()
                    .map(|l| l.iter().map(|r| format!("<{r}>")).collect())
                    .unwrap_or_default();
                refs.push(id.clone());
                builder = builder.in_reply_to(id).references(refs.join(" "));
            }
        }

        // Kopf des Verlaufs wie in Outlook, darunter die Ursprungsmail unverändert.
        let from = join(&addresses(m.from()));
        let sent = m
            .date()
            .map(|d| format::long_date(d.to_timestamp()))
            .unwrap_or_default();
        let to_line = join(&addresses(m.to()));
        let cc_line = join(&addresses(m.cc()));
        let subject = m.subject().unwrap_or_default();
        let mut head_plain = format!("Von: {from}\nGesendet: {sent}\nAn: {to_line}\n");
        let mut head_html = format!(
            "<b>Von:</b> {}<br><b>Gesendet:</b> {}<br><b>An:</b> {}<br>",
            escape(&from),
            escape(&sent),
            escape(&to_line)
        );
        if !cc_line.is_empty() {
            head_plain.push_str(&format!("Cc: {cc_line}\n"));
            head_html.push_str(&format!("<b>Cc:</b> {}<br>", escape(&cc_line)));
        }
        head_plain.push_str(&format!("Betreff: {subject}\n"));
        head_html.push_str(&format!("<b>Betreff:</b> {}", escape(subject)));

        let old_plain = m.body_text(0).map(|t| t.into_owned()).unwrap_or_default();
        let real_html = m
            .html_part(0)
            .map(|p| matches!(p.body, mail_parser::PartType::Html(_)))
            .unwrap_or(false);
        let old_html = if real_html {
            let h = m.body_html(0).map(|t| t.into_owned()).unwrap_or_default();
            body_inner(&h).to_string()
        } else {
            format!(
                "<div style=\"font-family:'Segoe UI',Calibri,Arial,sans-serif;font-size:11pt\">{}</div>",
                text_as_html(&old_plain)
            )
        };

        plain.push_str(&format!(
            "\n\n-------- Ursprüngliche Nachricht --------\n{head_plain}\n{}",
            old_plain.trim_end()
        ));
        html.push_str(&format!(
            "<br><div style=\"border-top:1px solid #C8C8C8;padding-top:8px;font-family:'Segoe UI',Calibri,Arial,sans-serif;font-size:11pt\">{head_html}</div><br>{old_html}"
        ));

        // Bilder, die im Verlauf eingebettet sind, wandern mit, sonst fehlen sie beim Empfänger.
        for part in m.parts.iter() {
            let Some(cid) = part.content_id() else {
                continue;
            };
            let cid = cid.trim_matches(|c| c == '<' || c == '>').to_string();
            if !old_html.contains(&format!("cid:{cid}")) {
                continue;
            }
            let ct = part
                .content_type()
                .map(|c| format!("{}/{}", c.ctype(), c.subtype().unwrap_or("octet-stream")))
                .and_then(|c| ContentType::parse(&c).ok())
                .unwrap_or(ContentType::parse("application/octet-stream").unwrap());
            total += part.contents().len() as u64;
            inline.push(MimeAttachment::new_inline(cid).body(part.contents().to_vec(), ct));
        }
    }

    for a in &draft.attachments {
        let (name, data) = if a.original_index >= 0 {
            let raw = original
                .ok_or_else(|| invalid(format!("Der Anhang „{}“ ist nicht mehr da.", a.name)))?;
            mime::attachment(raw, a.original_index as usize)
                .ok_or_else(|| invalid(format!("Der Anhang „{}“ ist nicht mehr da.", a.name)))?
        } else {
            let data = std::fs::read(&a.path).map_err(|e| {
                invalid(format!(
                    "Die Datei „{}“ lässt sich nicht lesen ({e}).",
                    a.name
                ))
            })?;
            (a.name.clone(), data)
        };
        total += data.len() as u64;
        if total > MAX_ATTACHMENT_BYTES {
            return Err(invalid(
                "Die Anhänge sind zusammen größer als 25 MB. So große Mails nehmen die meisten Server nicht an.",
            ));
        }
        let ct = mime_type(&name);
        files.push(MimeAttachment::new(name).body(data, ct));
    }

    let body = if inline.is_empty() {
        MultiPart::alternative_plain_html(plain, html)
    } else {
        let mut related = MultiPart::related().singlepart(SinglePart::html(html));
        for part in inline {
            related = related.singlepart(part);
        }
        MultiPart::alternative()
            .singlepart(SinglePart::plain(plain))
            .multipart(related)
    };
    let message = if files.is_empty() {
        builder.multipart(body)
    } else {
        let mut mixed = MultiPart::mixed().multipart(body);
        for part in files {
            mixed = mixed.singlepart(part);
        }
        builder.multipart(mixed)
    }
    .map_err(|e| invalid(format!("Die Mail lässt sich so nicht bauen: {e}")))?;
    Ok(Built {
        message,
        recipients,
    })
}

/// Die Antwort auf eine Termineinladung: ein kurzer Satz und der Kalenderteil, den das Programm
/// des Einladenden automatisch auswertet.
pub(crate) fn invitation_reply(
    account: &AccountRow,
    organizer: &str,
    subject: &str,
    text: &str,
    calendar: &str,
) -> Result<Message> {
    let from_address: lettre::Address = account.email.parse().map_err(|_| {
        invalid(format!(
            "Die Adresse des Kontos stimmt nicht: {}",
            account.email
        ))
    })?;
    let to: lettre::Address = organizer.parse().map_err(|_| {
        invalid(format!(
            "Die Adresse des Einladenden stimmt nicht: {organizer}"
        ))
    })?;
    let from_name = if account.name.trim().is_empty() || account.name.contains('@') {
        None
    } else {
        Some(account.name.trim().to_string())
    };
    let calendar_type = ContentType::parse("text/calendar; method=REPLY; charset=UTF-8")
        .map_err(|e| invalid(format!("Kalenderteil: {e}")))?;
    Message::builder()
        .from(Mailbox::new(from_name, from_address))
        .to(Mailbox::new(None, to))
        .message_id(None)
        .subject(subject)
        .multipart(
            MultiPart::alternative()
                .singlepart(SinglePart::plain(text.to_string()))
                .singlepart(
                    SinglePart::builder()
                        .header(calendar_type)
                        .body(calendar.to_string()),
                ),
        )
        .map_err(|e| invalid(format!("Die Antwort lässt sich so nicht bauen: {e}")))
}

/// Eine Einladung, ihre Aktualisierung oder Absage an die Teilnehmer: Text für alle, dazu der Termin
/// als Kalenderteil, den Outlook, Thunderbird und andere als Einladung erkennen.
pub(crate) fn calendar_mail(
    account: &AccountRow,
    to: &[(String, String)],
    subject: &str,
    text: &str,
    calendar: &str,
    method: &str,
) -> Result<Message> {
    let from_address: lettre::Address = account.email.parse().map_err(|_| {
        invalid(format!(
            "Die Adresse des Kontos stimmt nicht: {}",
            account.email
        ))
    })?;
    let from_name = if account.name.trim().is_empty() || account.name.contains('@') {
        None
    } else {
        Some(account.name.trim().to_string())
    };
    let calendar_type =
        ContentType::parse(&format!("text/calendar; method={method}; charset=UTF-8"))
            .map_err(|e| invalid(format!("Kalenderteil: {e}")))?;
    let mut builder = Message::builder()
        .from(Mailbox::new(from_name, from_address))
        .message_id(None)
        .subject(subject);
    for (name, email) in to {
        let address: lettre::Address = email
            .parse()
            .map_err(|_| invalid(format!("„{email}“ ist keine Mailadresse.")))?;
        let name = Some(name.trim().to_string()).filter(|n| !n.is_empty());
        builder = builder.to(Mailbox::new(name, address));
    }
    builder
        .multipart(
            MultiPart::alternative()
                .singlepart(SinglePart::plain(text.to_string()))
                .singlepart(
                    SinglePart::builder()
                        .header(calendar_type)
                        .body(calendar.to_string()),
                ),
        )
        .map_err(|e| invalid(format!("Die Einladung lässt sich so nicht bauen: {e}")))
}

/// Verschickt die Mail über den Postausgangsserver des Kontos.
///
/// Antwortet der Server mit der eingetragenen Kombination aus Port und Verschlüsselung gar nicht
/// (typisch: 587 mit STARTTLS eingetragen, der Server spricht aber nur 465 mit TLS, oder umgekehrt;
/// dann wartet jede Seite auf die andere, bis die Zeit abläuft), probiert Mail42 die übliche andere
/// Kombination. Klappt die, kommt sie zurück, damit sie für das Konto gespeichert wird.
pub(crate) fn send_smtp(
    account: &AccountRow,
    credential: &crate::oauth::Credential,
    message: &Message,
) -> Result<Option<(u16, Security)>> {
    let first = send_smtp_with(
        account,
        account.smtp_port,
        account.smtp_security,
        credential,
        message,
    );
    let err = match first {
        Ok(()) => return Ok(None),
        Err(e) => e,
    };
    if !matches!(err, Mail42Error::Connection(_)) {
        return Err(err);
    }
    for (port, security) in alternatives(account.smtp_port, account.smtp_security) {
        if send_smtp_with(account, port, security, credential, message).is_ok() {
            return Ok(Some((port, security)));
        }
    }
    Err(err)
}

/// Die üblichen anderen Kombinationen, wenn die eingetragene nicht antwortet.
fn alternatives(port: u16, security: Security) -> Vec<(u16, Security)> {
    let all = [(465, Security::Tls), (587, Security::StartTls)];
    let mut list: Vec<(u16, Security)> =
        all.into_iter().filter(|c| *c != (port, security)).collect();
    // Port stimmt, Verschlüsselung passt nicht dazu: zuerst nur die Verschlüsselung tauschen.
    let swapped = match (port, security) {
        (p, Security::StartTls) if p != 587 => Some((p, Security::Tls)),
        (p, Security::Tls) if p != 465 => Some((p, Security::StartTls)),
        _ => None,
    };
    if let Some(first) = swapped {
        list.retain(|c| *c != first);
        list.insert(0, first);
    }
    list
}

fn send_smtp_with(
    account: &AccountRow,
    port: u16,
    security: Security,
    credential: &crate::oauth::Credential,
    message: &Message,
) -> Result<()> {
    let host = account.smtp_host.trim();
    if host.is_empty() {
        return Err(invalid(
            "Für dieses Konto ist kein Server zum Senden eingetragen.",
        ));
    }
    let tls = || {
        TlsParameters::new(host.to_string())
            .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung zu {host}: {e}")))
    };
    let mut builder = SmtpTransport::builder_dangerous(host)
        .port(port)
        .timeout(Some(Duration::from_secs(20)));
    builder = match security {
        Security::Tls => builder.tls(Tls::Wrapper(tls()?)),
        Security::StartTls => builder.tls(Tls::Required(tls()?)),
        Security::None => builder.tls(Tls::None),
    };
    if !account.username.is_empty() {
        builder = match credential {
            crate::oauth::Credential::Password(password) => {
                builder.credentials(Credentials::new(account.username.clone(), password.clone()))
            }
            crate::oauth::Credential::Bearer(token) => builder
                .credentials(Credentials::new(account.username.clone(), token.clone()))
                .authentication(vec![Mechanism::Xoauth2]),
        };
    }
    builder.build().send(message).map(|_| ()).map_err(|e| {
        let text = e.to_string();
        if text.contains("535") || text.to_lowercase().contains("authentication") {
            Mail42Error::Authentication(format!(
                "Der Server zum Senden lehnt die Anmeldung ab ({text})"
            ))
        } else if e.is_permanent() {
            Mail42Error::InvalidInput(format!("Der Server hat die Mail abgelehnt: {text}"))
        } else {
            let hint = if e.is_timeout() || text.contains("os error 35") || text.contains("timed out") {
                " (keine Antwort vom Server: Port oder Verschlüsselung in den Server-Einstellungen prüfen, üblich sind 465 mit TLS oder 587 mit STARTTLS)"
            } else {
                ""
            };
            Mail42Error::Connection(format!("Senden über {host} (Port {port}) hat nicht geklappt: {text}{hint}"))
        }
    })
}

/// „Gesendet an Anna Schmidt“ / „Gesendet an Anna Schmidt und 2 weitere“
pub(crate) fn sent_message(recipients: &[String]) -> String {
    match recipients {
        [] => "Gesendet".into(),
        [one] => format!("Gesendet an {one}"),
        [first, rest @ ..] => format!(
            "Gesendet an {first} und {}",
            if rest.len() == 1 {
                "1 weiteren".to_string()
            } else {
                format!("{} weitere", rest.len())
            }
        ),
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn editor_html_is_made_safe_and_found_again() {
        let dirty = "<p onclick=\"alert(1)\" style=\"color:red\">Hallo <b>Welt</b></p><script>x()</script><a href=\"javascript:alert(1)\">a</a> Kontoname";
        let safe = super::safe_editor_html(dirty);
        assert!(!safe.contains("script") && !safe.contains("onclick") && !safe.contains("javascript:"), "{safe}");
        assert!(safe.contains("<b>Welt</b>") && safe.contains("style=\"color:red\"") && safe.contains("Kontoname"), "{safe}");
        let mail = format!("<html><body><div {} style=\"x\"><div>Eins</div><u>zwei</u></div><br><div>Verlauf</div></body></html>", super::EDITOR_MARK);
        assert_eq!(super::editor_html(&mail), "<div>Eins</div><u>zwei</u>");
        assert_eq!(super::editor_html("<div>ohne</div>"), "");
    }

    use super::*;

    #[test]
    fn other_smtp_settings_are_tried() {
        assert_eq!(
            alternatives(587, Security::StartTls),
            vec![(465, Security::Tls)]
        );
        assert_eq!(
            alternatives(465, Security::Tls),
            vec![(587, Security::StartTls)]
        );
        assert_eq!(
            alternatives(465, Security::StartTls),
            vec![(465, Security::Tls), (587, Security::StartTls)]
        );
        assert_eq!(
            alternatives(25, Security::None),
            vec![(465, Security::Tls), (587, Security::StartTls)]
        );
    }

    #[test]
    fn reply_to_mail_from_my_other_account_goes_back_to_it() {
        let account = AccountRow {
            id: 2, kind: crate::AccountKind::Imap, name: String::new(), email: "erika@googlemail.com".into(),
            color: String::new(), imap_host: String::new(), imap_port: 993, imap_security: Security::Tls,
            username: String::new(), last_sync: 0, smtp_host: String::new(), smtp_port: 465,
            smtp_security: Security::Tls, label: "Google".into(), logo: String::new(),
        };
        let own: std::collections::HashSet<String> =
            ["erika@googlemail.com", "erika@gmail.com", "e.muster@firma.example"].iter().map(|s| s.to_string()).collect();
        let from_work = b"From: Erika Muster <e.muster@firma.example>\r\nTo: erika@googlemail.com\r\nSubject: Test\r\nMessage-ID: <a@x>\r\n\r\nHallo\r\n";
        let d = derived_draft(&account, &own, 1, from_work, DraftKind::Reply, "").unwrap();
        assert_eq!(d.to, "Erika Muster <e.muster@firma.example>");
        // Aus „Gesendet“ dieses Kontos: wieder an den Empfänger.
        let sent = b"From: erika@gmail.com\r\nTo: Anna <anna@example.org>\r\nSubject: Test\r\nMessage-ID: <b@x>\r\n\r\nHallo\r\n";
        let d = derived_draft(&account, &own, 1, sent, DraftKind::Reply, "").unwrap();
        assert_eq!(d.to, "Anna <anna@example.org>");
    }

    #[test]
    fn subjects_get_one_prefix() {
        assert_eq!(prefixed("Angebot", DraftKind::Reply), "AW: Angebot");
        assert_eq!(prefixed("Re: Angebot", DraftKind::Reply), "Re: Angebot");
        assert_eq!(prefixed("AW: Angebot", DraftKind::ReplyAll), "AW: Angebot");
        assert_eq!(
            prefixed("AW: Angebot", DraftKind::Forward),
            "WG: AW: Angebot"
        );
        assert_eq!(prefixed("Fwd: x", DraftKind::Forward), "Fwd: x");
    }

    #[test]
    fn recipients_split_on_comma_and_semicolon() {
        assert_eq!(
            split_recipients("a@x.de; Anna <b@x.de>,\"Müller, Jo\" <c@x.de>"),
            vec!["a@x.de", "Anna <b@x.de>", "\"Müller, Jo\" <c@x.de>"]
        );
        assert!(mailboxes("anna", "An").is_err());
        let list = mailboxes("Wüstenhagen, Lara <Lara.Wuestenhagen@karben.de>, b@x.de", "An").unwrap();
        assert_eq!(list.len(), 2);
        assert_eq!(list[0].name.as_deref(), Some("Wüstenhagen, Lara"));
        assert_eq!(list[0].email.to_string(), "Lara.Wuestenhagen@karben.de");
        assert_eq!(mailboxes(" a@x.de ;", "An").unwrap().len(), 1);
    }

    #[test]
    fn body_is_cut_out_of_a_full_document() {
        assert_eq!(
            body_inner("<html><BODY class=\"x\"><p>Hi</p></body></html>"),
            "<p>Hi</p>"
        );
        assert_eq!(body_inner("<p>Hi</p>"), "<p>Hi</p>");
    }

    #[test]
    fn success_message_names_people() {
        assert_eq!(sent_message(&["Anna".into()]), "Gesendet an Anna");
        assert_eq!(
            sent_message(&["Anna".into(), "Ben".into(), "Cem".into()]),
            "Gesendet an Anna und 2 weitere"
        );
    }
}

/// Gleiches Postfach, auch bei gmail.com/googlemail.com.
fn same_mailbox(a: &str, b: &str) -> bool {
    let norm = |x: &str| {
        let x = x.trim().to_lowercase();
        match x.rsplit_once('@') {
            Some((u, "googlemail.com")) => format!("{u}@gmail.com"),
            _ => x,
        }
    };
    norm(a) == norm(b)
}
