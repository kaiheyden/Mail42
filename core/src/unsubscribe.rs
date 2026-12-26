//! Abmelden von Newslettern mit einem Klick.
//!
//! Seriöse Newsletter sagen in ihren Kopfzeilen selbst, wie man sie abbestellt (List-Unsubscribe).
//! Mail42 nutzt genau das: am liebsten die Abmeldung ohne Umweg über eine Webseite (RFC 8058),
//! sonst eine Abmelde-Mail, und wenn es nur einen Link gibt, öffnet die App ihn im Browser.
//! Links im Text der Mail fasst Mail42 dafür nie an: die könnten überall hinführen.

use std::sync::Arc;
use std::time::Duration;

use crate::error::{Mail42Error, Result};

/// Was eine Mail zum Abmelden anbietet.
#[derive(Debug, Default, Clone, PartialEq)]
pub(crate) struct Targets {
    /// Abmelde-Adresse im Web (nur https).
    pub https: Option<String>,
    /// Abmelde-Mail: Adresse und Betreff.
    pub mailto: Option<(String, String)>,
    /// Der Absender unterstützt die Abmeldung mit einem Klick ohne Webseite.
    pub one_click: bool,
}

impl Targets {
    pub fn any(&self) -> bool {
        self.https.is_some() || self.mailto.is_some()
    }
}

/// Wert einer Kopfzeile, auch wenn sie über mehrere Zeilen geht.
fn header(raw: &[u8], name: &str) -> Option<String> {
    let text = String::from_utf8_lossy(raw);
    let head = text
        .split("\r\n\r\n")
        .next()
        .and_then(|h| h.split("\n\n").next())?;
    let mut found: Option<String> = None;
    for line in head.lines() {
        if let Some(value) = &mut found {
            if line.starts_with(' ') || line.starts_with('\t') {
                value.push(' ');
                value.push_str(line.trim());
                continue;
            }
            break;
        }
        if let Some((key, value)) = line.split_once(':') {
            if key.trim().eq_ignore_ascii_case(name) {
                found = Some(value.trim().to_string());
            }
        }
    }
    found
}

fn percent_decode(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && text.is_char_boundary(i + 1)
            && text.is_char_boundary(i + 3)
        {
            if let Ok(v) = u8::from_str_radix(&text[i + 1..i + 3], 16) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(if bytes[i] == b'+' { b' ' } else { bytes[i] });
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

pub(crate) fn targets(raw: &[u8]) -> Targets {
    let mut out = Targets::default();
    let Some(value) = header(raw, "List-Unsubscribe") else {
        return out;
    };
    for part in value.split('<').skip(1) {
        let Some(target) = part.split('>').next().map(str::trim) else {
            continue;
        };
        let lower = target.to_ascii_lowercase();
        if lower.starts_with("https://") && out.https.is_none() && safe_host(target) {
            out.https = Some(target.to_string());
        } else if lower.starts_with("mailto:") && out.mailto.is_none() {
            let rest = &target[7..];
            let (address, query) = rest.split_once('?').unwrap_or((rest, ""));
            let address = percent_decode(address);
            let subject = query
                .split('&')
                .find_map(|kv| {
                    let (k, v) = kv.split_once('=')?;
                    k.eq_ignore_ascii_case("subject").then(|| percent_decode(v))
                })
                .unwrap_or_else(|| "unsubscribe".into());
            if address.contains('@') && !address.contains([' ', ',', ';', '\r', '\n']) {
                out.mailto = Some((address, subject.replace(['\r', '\n'], " ")));
            }
        }
    }
    out.one_click = out.https.is_some()
        && header(raw, "List-Unsubscribe-Post").is_some_and(|v| {
            v.to_ascii_lowercase()
                .contains("list-unsubscribe=one-click")
        });
    out
}

/// Keine Adressen im eigenen Netz oder auf dem eigenen Rechner: Eine Mail darf Mail42 nicht dazu
/// bringen, Geräte in der Firma anzusprechen.
fn safe_host(url: &str) -> bool {
    let rest = &url["https://".len()..];
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    if authority.contains('@') || authority.starts_with('[') {
        return false;
    }
    let host = authority
        .split(':')
        .next()
        .unwrap_or("")
        .to_ascii_lowercase();
    if host.is_empty() || !host.contains('.') || host == "localhost" || host.ends_with(".local") {
        return false;
    }
    // Reine Zahlenadressen (IP) lehnen wir ganz ab.
    !host.chars().all(|c| c.is_ascii_digit() || c == '.')
}

/// Abmeldung mit einem Klick nach RFC 8058: eine kurze Nachricht an die Adresse des Absenders.
pub(crate) fn one_click(url: &str) -> Result<()> {
    let tls = native_tls::TlsConnector::new()
        .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
    let agent = ureq::AgentBuilder::new()
        .user_agent(crate::USER_AGENT)
        .tls_connector(Arc::new(tls))
        .timeout_connect(Duration::from_secs(15))
        .timeout_read(Duration::from_secs(30))
        .redirects(0)
        .build();
    match agent
        .post(url)
        .set("Content-Type", "application/x-www-form-urlencoded")
        .send_string("List-Unsubscribe=One-Click")
    {
        Ok(_) => Ok(()),
        // Eine Weiterleitung nach der Abmeldung (meist auf eine „Schade“-Seite) zählt als erledigt.
        Err(ureq::Error::Status(code, _)) if (300..400).contains(&code) => Ok(()),
        Err(ureq::Error::Status(code, _)) => Err(Mail42Error::Connection(format!(
            "Der Absender hat die Abmeldung nicht angenommen (Antwort {code})."
        ))),
        Err(e) => Err(Mail42Error::Connection(format!(
            "Die Abmeldung kam nicht durch ({e})."
        ))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_folded_headers_and_prefers_nothing_unsafe() {
        let raw = b"From: a@b.example\r\nList-Unsubscribe: <mailto:ab@news.example?subject=Abmelden%20bitte>,\r\n <https://news.example/u/123>\r\nList-Unsubscribe-Post: List-Unsubscribe=One-Click\r\nSubject: x\r\n\r\nList-Unsubscribe: <https://boese.example>\r\n";
        let t = targets(raw);
        assert_eq!(t.https.as_deref(), Some("https://news.example/u/123"));
        assert_eq!(
            t.mailto,
            Some(("ab@news.example".into(), "Abmelden bitte".into()))
        );
        assert!(t.one_click);
    }

    #[test]
    fn nothing_offered_means_nothing_found() {
        assert!(!targets(b"Subject: x\r\n\r\nText").any());
    }

    #[test]
    fn internal_and_plain_addresses_are_refused() {
        for bad in [
            "http://news.example/u",
            "https://192.168.1.1/u",
            "https://localhost/u",
            "https://drucker/u",
            "https://user@news.example/u",
            "https://[::1]/u",
            "https://nas.local/u",
        ] {
            let raw = format!("List-Unsubscribe: <{bad}>\r\n\r\n");
            assert_eq!(targets(raw.as_bytes()).https, None, "{bad}");
        }
    }

    #[test]
    fn one_click_needs_a_web_address() {
        let raw = b"List-Unsubscribe: <mailto:ab@news.example>\r\nList-Unsubscribe-Post: List-Unsubscribe=One-Click\r\n\r\n";
        let t = targets(raw);
        assert!(!t.one_click);
        assert_eq!(t.mailto.unwrap().1, "unsubscribe");
    }
}
