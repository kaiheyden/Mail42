//! „Auftrag aus Mail“: Aus einer Kundenmail wird ein Auftrag für den Leitstand oder für ES Office.
//!
//! Mail42 liest Kunde, Firma, Telefon, Anschrift und Anliegen aus der Mail und dem Adressbuch.
//! Der Auftrag geht dann entweder mit einem Klick an eine Adresse auf dem eigenen Server
//! (siehe docs/AUFTRAG-AUS-MAIL.md für das Format) oder als fertiger Text in die Zwischenablage.

use std::sync::Arc;
use std::time::Duration;

use crate::error::{Mail42Error, Result};
use crate::model::OrderDraft;

/// Unter dieser Kennung liegt der Zugangsschlüssel im Schlüsselbund des Betriebssystems.
pub(crate) const SECRET_ID: i64 = -1_000_000_042;
pub(crate) const URL_SETTING: &str = "order_url";

fn digits(text: &str) -> usize {
    text.chars().filter(|c| c.is_ascii_digit()).count()
}

/// Sucht eine Telefonnummer: zuerst hinter „Tel“, „Mobil“ und ähnlichem, sonst eine Zeile, die wie eine aussieht.
pub(crate) fn phone(text: &str) -> String {
    let number = |s: &str| -> Option<String> {
        let start = s.find(|c: char| c == '+' || c == '(' || c.is_ascii_digit())?;
        let candidate: String = s[start..]
            .chars()
            .take_while(|c| c.is_ascii_digit() || " +()/-.".contains(*c))
            .collect();
        let candidate = candidate.trim().trim_end_matches(['.', '-', '/']).trim();
        ((7..=16).contains(&digits(candidate))).then(|| candidate.to_string())
    };
    let labels = [
        "telefon", "tel.", "tel:", "tel ", "mobil", "handy", "fon:", "fon ", "phone",
    ];
    for line in text.lines() {
        let low = line.to_lowercase();
        if let Some(at) = labels
            .iter()
            .filter_map(|l| low.find(l).map(|i| i + l.len()))
            .min()
        {
            // Die Stelle stammt aus der kleingeschriebenen Zeile; bei gleicher Länge passt sie auch im Original.
            if low.len() == line.len() && line.is_char_boundary(at) {
                if let Some(n) = number(&line[at..]) {
                    return n;
                }
            }
        }
    }
    for line in text.lines() {
        let t = line.trim();
        if (t.starts_with('+') || t.starts_with('0')) && digits(t) * 10 >= t.chars().count() * 6 {
            if let Some(n) = number(t) {
                return n;
            }
        }
    }
    String::new()
}

/// Sucht eine Firma an ihrer Rechtsform („Bau Schmidt GmbH“).
pub(crate) fn company(text: &str) -> String {
    let forms = [
        " GmbH", " AG", " KG", " OHG", " UG", " e.K.", " e. K.", " eG", " e.V.", " GbR", " mbH",
    ];
    text.lines()
        .rev()
        .map(str::trim)
        .find(|l| l.chars().count() <= 70 && forms.iter().any(|f| l.contains(f)))
        .map(|l| {
            // Hinter der Firma hängt oft noch Anschrift oder Telefon: am ersten Trenner abschneiden.
            l.split(['|', '·', '•'])
                .next()
                .unwrap_or(l)
                .trim()
                .to_string()
        })
        .unwrap_or_default()
}

/// Sucht eine Anschrift: die Zeile mit Postleitzahl und Ort, davor die Straße.
pub(crate) fn address(text: &str) -> String {
    let lines: Vec<&str> = text.lines().map(str::trim).collect();
    let has_zip = |l: &str| {
        let chars: Vec<char> = l.chars().collect();
        chars.windows(6).any(|w| {
            w[..5].iter().all(|c| c.is_ascii_digit()) && w[5] == ' '
        }) && l.chars().count() <= 60
            && l.chars().filter(|c| c.is_alphabetic()).count() >= 3
            // Eine Postleitzahl steht frei, nicht mitten in einer längeren Zahl.
            && !chars.windows(6).any(|w| w.iter().all(|c| c.is_ascii_digit()))
    };
    for (i, line) in lines.iter().enumerate().rev() {
        if !has_zip(line) {
            continue;
        }
        let street = i.checked_sub(1).map(|j| lines[j]).filter(|s| {
            !s.is_empty() && s.chars().count() <= 60 && s.chars().any(|c| c.is_ascii_digit())
        });
        return match street {
            Some(s) => format!("{s}, {line}"),
            None => line.to_string(),
        };
    }
    String::new()
}

/// Das Anliegen: der Text der Mail ohne zitierte ältere Mails und ohne endlose Leerzeilen.
pub(crate) fn request(text: &str) -> String {
    let mut out: Vec<&str> = vec![];
    for line in text.lines() {
        let t = line.trim_end();
        let low = t.trim_start().to_lowercase();
        if t.trim_start().starts_with('>') {
            continue;
        }
        if (low.starts_with("am ") && low.contains("schrieb"))
            || low.starts_with("-----ursprüngliche nachricht")
            || low.starts_with("-----original message")
            || (low.starts_with("von:") && !out.is_empty())
        {
            break;
        }
        if t.trim().is_empty() && out.last().is_none_or(|l| l.trim().is_empty()) {
            continue;
        }
        out.push(t);
    }
    let joined = out.join("\n").trim().to_string();
    joined.chars().take(6000).collect()
}

/// Der Auftrag als lesbarer Text, zum Einfügen in ES Office oder eine Notiz.
pub(crate) fn as_text(d: &OrderDraft) -> String {
    let mut out = String::new();
    let mut line = |label: &str, value: &str| {
        if !value.trim().is_empty() {
            out.push_str(&format!("{label}: {}\n", value.trim()));
        }
    };
    line("Kunde", &d.customer);
    line("Firma", &d.company);
    line("E-Mail", &d.email);
    line("Telefon", &d.phone);
    line("Anschrift", &d.address);
    line("Betreff", &d.subject);
    line("Eingang", &d.received);
    if !d.attachments.is_empty() {
        line("Anhänge", &d.attachments.join(", "));
    }
    out.push_str("\nAnliegen:\n");
    out.push_str(d.text.trim());
    out.push('\n');
    out
}

fn local(url: &str) -> bool {
    let host = url
        .split("://")
        .nth(1)
        .unwrap_or("")
        .split(['/', ':'])
        .next()
        .unwrap_or("");
    host == "localhost" || host == "127.0.0.1"
}

pub(crate) fn check_url(url: &str) -> Result<()> {
    let u = url.trim();
    if u.is_empty() {
        return Ok(());
    }
    if u.starts_with("https://") || (u.starts_with("http://") && local(u)) {
        return Ok(());
    }
    Err(Mail42Error::InvalidInput(
        "Die Adresse muss mit https:// beginnen, damit der Auftrag verschlüsselt übertragen wird."
            .into(),
    ))
}

/// Schickt den Auftrag an den eigenen Server und gibt einen Satz für die Meldung zurück.
pub(crate) fn send(url: &str, token: &str, d: &OrderDraft, app_version: &str) -> Result<String> {
    let url = url.trim();
    if url.is_empty() {
        return Err(Mail42Error::InvalidInput(
            "Die Übergabe an den Leitstand ist noch nicht eingerichtet (Einstellungen, Pro, „Auftrag aus Mail“).".into(),
        ));
    }
    check_url(url)?;
    let body = serde_json::json!({
        "quelle": "mail42",
        "version": app_version,
        "kunde": {
            "name": d.customer,
            "firma": d.company,
            "email": d.email,
            "telefon": d.phone,
            "anschrift": d.address,
        },
        "betreff": d.subject,
        "text": d.text,
        "eingang": d.received_iso,
        "nachricht_id": d.message_header,
        "anhaenge": d.attachments,
    });
    let tls = native_tls::TlsConnector::new()
        .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
    let agent = ureq::AgentBuilder::new()
        .user_agent(crate::USER_AGENT)
        .tls_connector(Arc::new(tls))
        .timeout(Duration::from_secs(30))
        .redirects(0)
        .build();
    let mut request = agent
        .post(url)
        .set("Content-Type", "application/json; charset=utf-8")
        .set("Accept", "application/json");
    if !token.is_empty() {
        request = request.set("Authorization", &format!("Bearer {token}"));
    }
    match request.send_string(&body.to_string()) {
        Ok(response) => {
            let answer: serde_json::Value = response
                .into_string()
                .ok()
                .and_then(|t| serde_json::from_str(&t).ok())
                .unwrap_or_default();
            let number = ["nummer", "auftragsnummer", "id"]
                .iter()
                .find_map(|k| match &answer[*k] {
                    serde_json::Value::String(s) if !s.is_empty() => Some(s.clone()),
                    serde_json::Value::Number(n) => Some(n.to_string()),
                    _ => None,
                });
            Ok(match number {
                Some(n) => format!("Auftrag {n} im Leitstand angelegt"),
                None => "Auftrag an den Leitstand übergeben".into(),
            })
        }
        Err(ureq::Error::Status(401 | 403, _)) => Err(Mail42Error::Authentication(
            "Der Leitstand hat den Zugangsschlüssel abgelehnt.".into(),
        )),
        Err(ureq::Error::Status(code, response)) => {
            let detail: String = response
                .into_string()
                .unwrap_or_default()
                .chars()
                .take(200)
                .collect();
            Err(Mail42Error::Connection(format!(
                "Der Leitstand hat den Auftrag nicht angenommen (Fehler {code}). {}",
                detail.trim()
            )))
        }
        Err(_) => Err(Mail42Error::Connection(
            "Der Leitstand ist nicht erreichbar. Bitte die Adresse und die Internetverbindung prüfen.".into(),
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Read, Write};

    const MAIL: &str = "Hallo Herr Muster,\n\nunsere Alarmanlage meldet seit gestern eine Störung an Melder 4.\nKönnen Sie diese Woche jemanden schicken?\n\n\n\nViele Grüße\nAnna Schmidt\nBau Schmidt GmbH | Geschäftsführung\nIndustriestraße 12\n61118 Bad Vilbel\nTel.: +49 6101 555-0123\nMobil 0171 2345678\n\nAm 30.11.2026 um 10:12 schrieb Kai Muster:\n> Guten Tag Frau Schmidt,\n> wie besprochen ...\n";

    #[test]
    fn customer_details_are_found_in_the_mail() {
        assert_eq!(phone(MAIL), "+49 6101 555-0123");
        assert_eq!(company(MAIL), "Bau Schmidt GmbH");
        assert_eq!(address(MAIL), "Industriestraße 12, 61118 Bad Vilbel");
        let text = request(MAIL);
        assert!(text.starts_with("Hallo Herr Muster,"));
        assert!(text.contains("Melder 4"));
        assert!(!text.contains("wie besprochen"));
        assert!(!text.contains("schrieb"));
        assert!(!text.contains("\n\n\n"));
        // Ohne Angaben bleibt alles leer statt geraten.
        assert_eq!(phone("Rechnung 2026-11873 über 1.284,60 EUR"), "");
        assert_eq!(company("Hallo, bis morgen!"), "");
        assert_eq!(address("Bestellung 1234567 ist unterwegs"), "");
    }

    fn draft() -> OrderDraft {
        OrderDraft {
            message_id: 1,
            customer: "Anna Schmidt".into(),
            company: "Bau Schmidt GmbH".into(),
            email: "anna@bau-schmidt.example".into(),
            phone: phone(MAIL),
            address: address(MAIL),
            subject: "Störung Alarmanlage".into(),
            text: request(MAIL),
            received: "Dienstag, 1. Dezember 2026 um 19:46".into(),
            received_iso: "2026-12-01T19:46:00+01:00".into(),
            message_header: "<abc@bau-schmidt.example>".into(),
            attachments: vec!["Foto.jpg".into()],
        }
    }

    #[test]
    fn text_for_the_clipboard_is_readable() {
        let text = as_text(&draft());
        assert!(text.starts_with("Kunde: Anna Schmidt\nFirma: Bau Schmidt GmbH\n"));
        assert!(text.contains("Telefon: +49 6101 555-0123\n"));
        assert!(text.contains("Anhänge: Foto.jpg\n"));
        assert!(text.contains("\nAnliegen:\nHallo Herr Muster,"));
    }

    #[test]
    fn only_encrypted_addresses_are_accepted() {
        assert!(check_url("https://leitstand.example/api/auftraege").is_ok());
        assert!(check_url("http://127.0.0.1:8080/x").is_ok());
        assert!(check_url("http://leitstand.example/api").is_err());
        assert!(check_url("").is_ok());
        assert!(send("", "", &draft(), "0.1").is_err());
    }

    /// Ein winziger Server nimmt genau einen Auftrag an und merkt sich, was ankam.
    fn serve(
        status: &'static str,
        answer: &'static str,
    ) -> (String, std::thread::JoinHandle<String>) {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!(
            "http://127.0.0.1:{}/api/auftraege",
            listener.local_addr().unwrap().port()
        );
        let handle = std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut seen = Vec::new();
            let mut buf = [0u8; 4096];
            loop {
                let n = stream.read(&mut buf).unwrap();
                seen.extend_from_slice(&buf[..n]);
                let text = String::from_utf8_lossy(&seen).to_string();
                if let Some(head_end) = text.find("\r\n\r\n") {
                    let length = text
                        .lines()
                        .find_map(|l| {
                            l.to_lowercase()
                                .strip_prefix("content-length:")
                                .map(|v| v.trim().parse::<usize>().unwrap())
                        })
                        .unwrap_or(0);
                    if seen.len() >= head_end + 4 + length || n == 0 {
                        break;
                    }
                }
            }
            let reply = format!(
                "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{answer}",
                answer.len()
            );
            stream.write_all(reply.as_bytes()).unwrap();
            String::from_utf8_lossy(&seen).to_string()
        });
        (url, handle)
    }

    #[test]
    fn order_is_posted_with_the_key_and_the_number_comes_back() {
        let (url, server) = serve("201 Created", "{\"nummer\":\"A-2026-0412\"}");
        let said = send(&url, "geheim-123", &draft(), "0.1.60").unwrap();
        assert_eq!(said, "Auftrag A-2026-0412 im Leitstand angelegt");
        let request = server.join().unwrap();
        assert!(request.starts_with("POST /api/auftraege "));
        assert!(request
            .to_lowercase()
            .contains("authorization: bearer geheim-123"));
        let body: serde_json::Value =
            serde_json::from_str(request.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(body["quelle"], "mail42");
        assert_eq!(body["kunde"]["firma"], "Bau Schmidt GmbH");
        assert_eq!(body["kunde"]["telefon"], "+49 6101 555-0123");
        assert_eq!(body["eingang"], "2026-12-01T19:46:00+01:00");
        assert_eq!(body["anhaenge"][0], "Foto.jpg");

        let (url, server) = serve("401 Unauthorized", "{}");
        assert!(matches!(
            send(&url, "falsch", &draft(), "0.1.60"),
            Err(Mail42Error::Authentication(_))
        ));
        server.join().unwrap();
    }
}
