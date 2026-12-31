//! Firmenlogos der Absender (BIMI, „Brand Indicators for Message Identification“).
//!
//! Firmen hinterlegen im DNS unter `default._bimi.<domain>` einen Verweis auf ihr Logo (SVG). Mail42 zeigt
//! es nur, wenn der Empfangsserver die Mail als echt bestätigt hat (`dmarc=pass` in der obersten
//! Kopfzeile `Authentication-Results`): sonst bekäme ein gefälschter Absender ein vertrauenswürdiges Logo.
//!
//! Das SVG wird nie angezeigt, sondern hier einmal in ein kleines PNG umgewandelt (ohne Skripte, ohne
//! Schriften, ohne Nachladen) und pro Domain zwischengespeichert. Ausgeschaltet (Standard) fragt Mail42
//! nichts nach außen.

use std::path::Path;
use std::time::Duration;

use crate::error::{Mail42Error, Result};

/// Kantenlänge des gespeicherten Logos in Pixeln.
const SIZE: u32 = 96;
/// Größer darf ein Logo nicht sein (BIMI-Logos sind meist wenige Kilobyte).
const MAX_SVG: u64 = 256 * 1024;
/// Hat eine Domain kein Logo, wird erst nach so vielen Sekunden wieder nachgesehen.
pub(crate) const RETRY_SECONDS: i64 = 7 * 24 * 3600;

/// Die Domain des Absenders, wenn der Empfangsserver die Mail als echt bestätigt hat, sonst `None`.
pub(crate) fn verified_domain(raw: &[u8]) -> Option<String> {
    // Nur den Kopf ansehen.
    let end = raw
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .map(|p| p + 4)
        .or_else(|| raw.windows(2).position(|w| w == b"\n\n").map(|p| p + 2))
        .unwrap_or(raw.len());
    let m = mail_parser::MessageParser::default().parse_headers(&raw[..end])?;
    let auth = m
        .headers()
        .iter()
        .find(|h| h.name().eq_ignore_ascii_case("Authentication-Results"))
        .and_then(|h| h.value().as_text())?
        .to_lowercase();
    if !auth.contains("dmarc=pass") {
        return None;
    }
    let from = m.from()?.first()?.address()?.trim().to_lowercase();
    let domain = from.rsplit_once('@')?.1.trim_end_matches('>').to_string();
    valid_domain(&domain).then_some(domain)
}

fn valid_domain(d: &str) -> bool {
    !d.is_empty()
        && d.len() < 200
        && d.contains('.')
        && d.chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-')
}

/// Wo nachgesehen wird: erst die Domain selbst, dann die übergeordnete (news.firma.de → firma.de).
fn candidates(domain: &str) -> Vec<String> {
    let parts: Vec<&str> = domain.split('.').collect();
    let mut out = vec![domain.to_string()];
    if parts.len() > 2 {
        // Bei „co.uk“, „com.au“ usw. gehören drei Teile zur Firma.
        let keep = if parts[parts.len() - 2].len() <= 3 && parts[parts.len() - 1].len() == 2 {
            3
        } else {
            2
        };
        if parts.len() > keep {
            out.push(parts[parts.len() - keep..].join("."));
        }
    }
    out
}

/// Aus „v=BIMI1; l=https://…/logo.svg; a=…“ die Logo-Adresse.
pub(crate) fn logo_url(record: &str) -> Option<String> {
    let record = record.trim();
    if !record.to_ascii_lowercase().starts_with("v=bimi1") {
        return None;
    }
    record.split(';').find_map(|tag| {
        let (k, v) = tag.trim().split_once('=')?;
        let v = v.trim();
        (k.trim().eq_ignore_ascii_case("l")
            && v.starts_with("https://")
            && !v.contains(char::is_whitespace))
        .then(|| v.to_string())
    })
}

fn agent() -> Result<ureq::Agent> {
    let tls = native_tls::TlsConnector::new()
        .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
    Ok(ureq::AgentBuilder::new()
        .user_agent(crate::USER_AGENT)
        .tls_connector(std::sync::Arc::new(tls))
        .timeout_connect(Duration::from_secs(6))
        .timeout(Duration::from_secs(12))
        .redirects(2)
        .build())
}

/// Der BIMI-Eintrag einer Domain, über DNS-over-HTTPS (Android-Apps kommen an TXT-Einträge nicht direkt).
fn txt_records(agent: &ureq::Agent, name: &str) -> Result<Vec<String>> {
    let response = agent
        .get("https://cloudflare-dns.com/dns-query")
        .query("name", name)
        .query("type", "TXT")
        .set("Accept", "application/dns-json")
        .call()
        .map_err(|e| Mail42Error::Connection(e.to_string()))?;
    let text = response
        .into_string()
        .map_err(|e| Mail42Error::Connection(e.to_string()))?;
    let json: serde_json::Value =
        serde_json::from_str(&text).map_err(|e| Mail42Error::Connection(e.to_string()))?;
    Ok(answers(&json))
}

/// Die TXT-Antworten aus der JSON-Antwort von DNS-over-HTTPS.
fn answers(json: &serde_json::Value) -> Vec<String> {
    json["Answer"]
        .as_array()
        .map(|a| {
            a.iter()
                .filter(|r| r["type"].as_u64() == Some(16))
                .filter_map(|r| r["data"].as_str())
                // TXT kommt in Anführungszeichen, lange Einträge in mehreren Stücken.
                .map(|d| {
                    d.split('"')
                        .enumerate()
                        .filter(|(i, _)| i % 2 == 1)
                        .map(|(_, s)| s)
                        .collect::<String>()
                })
                .collect()
        })
        .unwrap_or_default()
}

fn fetch_svg(agent: &ureq::Agent, url: &str) -> Result<Vec<u8>> {
    let response = agent
        .get(url)
        .call()
        .map_err(|e| Mail42Error::Connection(e.to_string()))?;
    let mut data = vec![];
    std::io::Read::read_to_end(
        &mut std::io::Read::take(response.into_reader(), MAX_SVG + 1),
        &mut data,
    )
    .map_err(|e| Mail42Error::Connection(e.to_string()))?;
    if data.len() as u64 > MAX_SVG {
        return Err(Mail42Error::InvalidInput("Logo zu groß".into()));
    }
    Ok(data)
}

/// SVG in ein quadratisches PNG umwandeln. Nichts wird nachgeladen, Text und eingebettete Bilder fallen weg.
pub(crate) fn render_png(svg: &[u8]) -> Option<Vec<u8>> {
    let tree = resvg::usvg::Tree::from_data(svg, &resvg::usvg::Options::default()).ok()?;
    let mut pixmap = resvg::tiny_skia::Pixmap::new(SIZE, SIZE)?;
    let size = tree.size();
    let scale = (SIZE as f32 / size.width()).min(SIZE as f32 / size.height());
    let dx = (SIZE as f32 - size.width() * scale) / 2.0;
    let dy = (SIZE as f32 - size.height() * scale) / 2.0;
    resvg::render(
        &tree,
        resvg::tiny_skia::Transform::from_row(scale, 0.0, 0.0, scale, dx, dy),
        &mut pixmap.as_mut(),
    );
    pixmap.encode_png().ok()
}

/// Das Logo einer Domain holen und als PNG in `dir` ablegen. `Ok(None)`: die Firma hat keins.
pub(crate) fn fetch_logo(dir: &Path, domain: &str) -> Result<Option<String>> {
    let agent = agent()?;
    for name in candidates(domain) {
        let url = txt_records(&agent, &format!("default._bimi.{name}"))?
            .iter()
            .find_map(|r| logo_url(r));
        let Some(url) = url else { continue };
        let svg = fetch_svg(&agent, &url)?;
        let Some(png) = render_png(&svg) else {
            return Ok(None);
        };
        std::fs::create_dir_all(dir).map_err(|e| Mail42Error::Storage(e.to_string()))?;
        let path = dir.join(format!("{domain}.png"));
        std::fs::write(&path, png).map_err(|e| Mail42Error::Storage(e.to_string()))?;
        return Ok(Some(path.to_string_lossy().into_owned()));
    }
    Ok(None)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_confirmed_senders_get_a_logo() {
        let ok = b"Authentication-Results: mx.google.com; dkim=pass; spf=pass; dmarc=pass (p=REJECT) header.from=paypal.de\r\nFrom: PayPal <service@paypal.de>\r\nSubject: Hallo\r\n\r\nText";
        assert_eq!(verified_domain(ok).as_deref(), Some("paypal.de"));
        let fake = b"Authentication-Results: mx.google.com; dmarc=fail\r\nFrom: PayPal <service@paypal.de>\r\n\r\nText";
        assert_eq!(verified_domain(fake), None);
        let none = b"From: PayPal <service@paypal.de>\r\n\r\nText";
        assert_eq!(verified_domain(none), None);
    }

    #[test]
    fn reads_the_bimi_record() {
        assert_eq!(
            logo_url("v=BIMI1; l=https://example.com/logo.svg; a=https://example.com/vmc.pem")
                .as_deref(),
            Some("https://example.com/logo.svg")
        );
        assert_eq!(logo_url("v=BIMI1; l=http://example.com/logo.svg"), None);
        assert_eq!(logo_url("v=spf1 include:x"), None);
        let doh = serde_json::json!({"Answer": [
            {"type": 5, "data": "x.example."},
            {"type": 16, "data": "\"v=BIMI1; l=https://firma.example/lo\" \"go.svg\""}
        ]});
        assert_eq!(
            answers(&doh),
            vec!["v=BIMI1; l=https://firma.example/logo.svg"]
        );
        assert_eq!(
            candidates("news.firma.de"),
            vec!["news.firma.de", "firma.de"]
        );
        assert_eq!(
            candidates("mail.shop.co.uk"),
            vec!["mail.shop.co.uk", "shop.co.uk"]
        );
    }

    #[test]
    fn renders_svg_without_loading_anything() {
        let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><script>alert(1)</script><image href="https://tracker.example/x.png" width="10" height="10"/><circle cx="5" cy="5" r="4" fill="#e4002b"/></svg>"##;
        let png = render_png(svg).unwrap();
        assert!(png.starts_with(b"\x89PNG"));
    }
}
