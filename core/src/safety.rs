//! Schutz vor Täuschung: Warnungen zu einer Mail, die aus festen Regeln entstehen (ohne KI, ohne Internet).
//! Lieber wenige, klare Hinweise als viele, die niemand mehr liest.

use std::collections::HashSet;

use mail_parser::Message;

/// Der Teil einer Domain, der jemandem gehört: „mail.bank.de“ wird zu „bank.de“, „shop.firma.co.uk“ zu „firma.co.uk“.
pub(crate) fn owner_domain(host: &str) -> String {
    let host = host.trim().trim_end_matches('.').to_lowercase();
    let labels: Vec<&str> = host.split('.').filter(|l| !l.is_empty()).collect();
    if labels.len() <= 2 {
        return labels.join(".");
    }
    let second = labels[labels.len() - 2];
    let top = labels[labels.len() - 1];
    let shared =
        top.len() == 2 && ["co", "com", "org", "net", "ac", "gov", "edu"].contains(&second);
    let keep = if shared { 3 } else { 2 };
    labels[labels.len() - keep..].join(".")
}

fn host_of_url(url: &str) -> Option<String> {
    let rest = url
        .trim()
        .strip_prefix("https://")
        .or_else(|| url.trim().strip_prefix("http://"))?;
    let host = rest.split(['/', '?', '#']).next()?;
    let host = host.rsplit('@').next()?; // „https://bank.de@boese.example“ führt zu boese.example
    let host = host.split(':').next()?.to_lowercase();
    (host.contains('.') && !host.contains(' ')).then_some(host)
}

/// Sieht der Text aus wie eine Internetadresse? Dann liefert das ihre Domain.
fn domain_in_text(text: &str) -> Option<String> {
    let t = text.trim().to_lowercase();
    if t.is_empty() || t.contains(' ') || t.contains('@') {
        return None;
    }
    let stripped = t
        .strip_prefix("https://")
        .or_else(|| t.strip_prefix("http://"))
        .unwrap_or(&t);
    let host = stripped.split(['/', '?', '#']).next()?.split(':').next()?;
    let labels: Vec<&str> = host.split('.').collect();
    let top = labels.last()?;
    let looks_like_domain = labels.len() >= 2
        && labels
            .iter()
            .all(|l| !l.is_empty() && l.chars().all(|c| c.is_ascii_alphanumeric() || c == '-'))
        && top.len() >= 2
        && top.chars().all(|c| c.is_ascii_alphabetic());
    looks_like_domain.then(|| host.to_string())
}

fn strip_tags(html: &str) -> String {
    let mut out = String::new();
    let mut inside = false;
    for c in html.chars() {
        match c {
            '<' => inside = true,
            '>' => inside = false,
            c if !inside => out.push(c),
            _ => {}
        }
    }
    html_escape::decode_html_entities(&out).trim().to_string()
}

fn attribute(tag: &str, name: &str) -> Option<String> {
    let lower = tag.to_lowercase();
    let mut from = 0;
    while let Some(pos) = lower[from..].find(name) {
        let at = from + pos;
        let before_ok = at == 0 || lower.as_bytes()[at - 1].is_ascii_whitespace();
        let rest = tag[at + name.len()..].trim_start();
        if before_ok && rest.starts_with('=') {
            let value = rest[1..].trim_start();
            let v = match value.chars().next() {
                Some(q @ ('"' | '\'')) => value[1..].split(q).next().unwrap_or(""),
                _ => value
                    .split(|c: char| c.is_whitespace() || c == '>')
                    .next()
                    .unwrap_or(""),
            };
            return Some(html_escape::decode_html_entities(v).to_string());
        }
        from = at + name.len();
    }
    None
}

/// Links, deren sichtbarer Text eine andere Adresse verspricht, als sie wirklich öffnen: (angezeigt, tatsächlich).
pub(crate) fn link_mismatches(html: &str) -> Vec<(String, String)> {
    let lower = html.to_lowercase();
    let mut out: Vec<(String, String)> = vec![];
    let mut pos = 0;
    while let Some(found) = lower[pos..].find("<a") {
        let start = pos + found;
        let after = lower.as_bytes().get(start + 2).copied();
        if !matches!(after, Some(b' ' | b'\t' | b'\r' | b'\n')) {
            pos = start + 2;
            continue;
        }
        let Some(tag_end) = lower[start..].find('>').map(|e| start + e) else {
            break;
        };
        let Some(close) = lower[tag_end..].find("</a").map(|e| tag_end + e) else {
            break;
        };
        let tag = &html[start..tag_end];
        let text = strip_tags(&html[tag_end + 1..close]);
        pos = close + 3;
        let Some(actual) = attribute(tag, "href").and_then(|h| host_of_url(&h)) else {
            continue;
        };
        let Some(shown) = domain_in_text(&text) else {
            continue;
        };
        if owner_domain(&shown) != owner_domain(&actual)
            && !out.iter().any(|(s, a)| *s == shown && *a == actual)
        {
            out.push((shown, actual));
        }
    }
    out
}

fn domain_of(email: &str) -> String {
    email.rsplit('@').next().unwrap_or("").to_lowercase()
}

/// Alle Warnungen zu einer Mail, die wichtigste zuerst. `own_names` sind die Namen der eigenen Konten,
/// `own_addresses` die eigenen Adressen.
pub(crate) fn warnings(
    m: &Message<'_>,
    html: Option<&str>,
    own_names: &HashSet<String>,
    own_addresses: &HashSet<String>,
) -> Vec<String> {
    let mut out = vec![];
    let from = m.from().and_then(|a| a.first());
    let from_name = from.and_then(|a| a.name()).unwrap_or_default().trim();
    let from_email = from
        .and_then(|a| a.address())
        .unwrap_or_default()
        .trim()
        .to_lowercase();
    let own = own_addresses.contains(&from_email);

    // 1. Der eigene Mailserver hat geprüft, ob der Absender echt ist (oberste Kopfzeile zählt).
    let auth = m
        .headers()
        .iter()
        .find(|h| h.name().eq_ignore_ascii_case("Authentication-Results"))
        .and_then(|h| h.value().as_text())
        .unwrap_or_default()
        .to_lowercase();
    if auth.contains("dmarc=fail") {
        out.push(format!(
            "Der Absender ließ sich nicht bestätigen: Die Mail gibt vor, von {} zu kommen, hat die Echtheitsprüfung aber nicht bestanden.",
            domain_of(&from_email)
        ));
    } else if auth.contains("spf=fail") && !auth.contains("dkim=pass") {
        out.push(
            "Der Absender ließ sich nicht bestätigen: Die Mail kam von einem Server, der für diese Adresse nicht senden darf.".into(),
        );
    }

    // 2. Der angezeigte Name gibt sich als jemand anderes aus.
    if !own && !from_name.is_empty() {
        if let Some(inside) = from_name
            .split(|c: char| c.is_whitespace() || c == '<' || c == '>' || c == '(' || c == ')')
            .find(|w| w.contains('@') && w.contains('.'))
        {
            if owner_domain(&domain_of(inside)) != owner_domain(&domain_of(&from_email)) {
                out.push(format!(
                    "Der Absender zeigt die Adresse {} als Namen, schreibt aber von {from_email}.",
                    inside.trim_matches(|c: char| !c.is_alphanumeric())
                ));
            }
        } else if own_names.contains(&from_name.to_lowercase()) {
            out.push(format!(
                "Der Absender nennt sich „{from_name}“ wie eines deiner Konten, schreibt aber von der fremden Adresse {from_email}."
            ));
        }
    }

    // 3. Antworten sollen woanders hingehen als zum Absender.
    if let Some(reply) = m
        .reply_to()
        .and_then(|a| a.first())
        .and_then(|a| a.address())
    {
        let reply = reply.trim().to_lowercase();
        if !from_email.is_empty()
            && owner_domain(&domain_of(&reply)) != owner_domain(&domain_of(&from_email))
        {
            out.push(format!(
                "Antworten auf diese Mail gehen nicht an den Absender, sondern an {reply}."
            ));
        }
    }

    // 4. Links, die etwas anderes öffnen, als sie anzeigen.
    if let Some(html) = html {
        let wrong = link_mismatches(html);
        if let Some((shown, actual)) = wrong.first() {
            out.push(if wrong.len() == 1 {
                format!("Ein Link zeigt „{shown}“ an, führt aber zu „{actual}“.")
            } else {
                format!(
                    "{} Links führen woanders hin, als sie anzeigen. Zum Beispiel zeigt einer „{shown}“ an, führt aber zu „{actual}“.",
                    wrong.len()
                )
            });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn owner_domain_keeps_the_registered_part() {
        assert_eq!(owner_domain("mail.bank.de"), "bank.de");
        assert_eq!(owner_domain("bank.de"), "bank.de");
        assert_eq!(owner_domain("shop.firma.co.uk"), "firma.co.uk");
    }

    #[test]
    fn links_that_lie_are_found() {
        let html = r#"<p><a href="https://www.bank.de/login">www.bank.de</a>
            <a class="x" href='https://boese.example/bank.de'>https://www.bank.de/konto</a>
            <a href="https://shop.example/a">Hier klicken</a>
            <a href="https://bank.de@klau.example/x"><b>bank.de</b></a>
            <abbr title="x">y</abbr></p>"#;
        assert_eq!(
            link_mismatches(html),
            vec![
                ("www.bank.de".to_string(), "boese.example".to_string()),
                ("bank.de".to_string(), "klau.example".to_string())
            ]
        );
    }

    fn warn(raw: &str) -> Vec<String> {
        let m = mail_parser::MessageParser::default()
            .parse(raw.as_bytes())
            .unwrap();
        let html = m.body_html(0).map(|h| h.into_owned());
        let names: HashSet<String> = ["kai muster".to_string()].into();
        let own: HashSet<String> = ["kai@firma.example".to_string()].into();
        warnings(&m, html.as_deref(), &names, &own)
    }

    #[test]
    fn honest_mail_has_no_warnings() {
        assert!(warn("From: Anna <anna@kunde.example>\r\nReply-To: anna@kunde.example\r\nAuthentication-Results: mx.firma.example; dmarc=pass\r\nSubject: Hallo\r\nContent-Type: text/html\r\n\r\n<a href=\"https://kunde.example/a\">kunde.example</a>").is_empty());
        // Eigene Mails mit eigenem Namen sind in Ordnung.
        assert!(warn("From: Kai Muster <kai@firma.example>\r\nSubject: x\r\n\r\nHallo").is_empty());
    }

    #[test]
    fn deception_is_named() {
        let w = warn("From: Kai Muster <chef@fremd.example>\r\nReply-To: geld@anders.example\r\nAuthentication-Results: mx.firma.example; spf=pass; dmarc=fail\r\nSubject: Eilt\r\nContent-Type: text/html\r\n\r\n<a href=\"https://klau.example\">www.bank.de</a>");
        assert_eq!(w.len(), 4, "{w:?}");
        assert!(w[0].contains("nicht bestätigen"));
        assert!(w[1].contains("wie eines deiner Konten"));
        assert!(w[2].contains("geld@anders.example"));
        assert!(w[3].contains("„www.bank.de“") && w[3].contains("„klau.example“"));

        let w = warn("From: \"service@bank.de\" <x@klau.example>\r\nSubject: x\r\n\r\nHallo");
        assert_eq!(w.len(), 1, "{w:?}");
        assert!(w[0].contains("service@bank.de") && w[0].contains("x@klau.example"));
    }
}
