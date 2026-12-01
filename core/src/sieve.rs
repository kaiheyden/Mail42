//! Abwesenheitsnotiz auf dem Mailserver (ManageSieve, RFC 5804, mit Sieve „vacation“, RFC 5230).
//!
//! Die Notiz liegt als kleines Skript `mail42-abwesenheit` auf dem Server und antwortet auch dann,
//! wenn Mail42 nicht läuft. Hat das Postfach schon ein eigenes aktives Skript (Filterregeln aus dem
//! Webmail), bleibt es erhalten: Unser Skript bindet es ein, und beim Abschalten wird es wieder aktiv.

use std::io::{Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::time::Duration;

use base64::Engine as _;

use crate::error::{Mail42Error, Result};
use crate::model::{OutOfOffice, Security};

pub(crate) const SCRIPT: &str = "mail42-abwesenheit";
const MARK: &str = "# mail42: ";

enum Stream {
    Plain(TcpStream),
    Tls(Box<native_tls::TlsStream<TcpStream>>),
    /// Nur für den Augenblick des Umschaltens auf Verschlüsselung.
    Closed,
}

impl Stream {
    fn read_byte(&mut self) -> Result<u8> {
        let mut b = [0u8; 1];
        let n = match self {
            Stream::Plain(s) => s.read(&mut b),
            Stream::Tls(s) => s.read(&mut b),
            Stream::Closed => Ok(0),
        }
        .map_err(gone)?;
        if n == 0 {
            return Err(Mail42Error::Connection(
                "Der Mailserver hat die Verbindung beendet.".into(),
            ));
        }
        Ok(b[0])
    }

    fn write_all(&mut self, data: &[u8]) -> Result<()> {
        match self {
            Stream::Plain(s) => s.write_all(data).and_then(|_| s.flush()),
            Stream::Tls(s) => s.write_all(data).and_then(|_| s.flush()),
            Stream::Closed => Ok(()),
        }
        .map_err(gone)
    }
}

fn gone(e: std::io::Error) -> Mail42Error {
    Mail42Error::Connection(format!("Verbindung zum Mailserver unterbrochen ({e})."))
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum Token {
    Atom(String),
    Text(String),
}

/// Eine Antwort des Servers: alle Zeilen davor und die Schlusszeile (OK, NO oder BYE).
struct Answer {
    lines: Vec<Vec<Token>>,
    ok: bool,
    message: String,
}

pub(crate) struct Params<'a> {
    pub host: &'a str,
    pub port: u16,
    /// Wie das Konto seine Mails holt. Nur bei „keine Verschlüsselung“ (Tests im eigenen Netz)
    /// darf auch diese Verbindung unverschlüsselt bleiben.
    pub security: Security,
    pub username: &'a str,
    pub password: &'a str,
}

pub(crate) struct Client {
    stream: Stream,
    /// Was der Server an Sieve-Erweiterungen kann, klein geschrieben.
    extensions: Vec<String>,
}

fn quote(text: &str) -> String {
    format!("\"{}\"", text.replace('\\', "\\\\").replace('"', "\\\""))
}

impl Client {
    pub(crate) fn connect(p: &Params<'_>) -> Result<Client> {
        let unreachable = || {
            Mail42Error::Connection(format!(
                "{} bietet keine Abwesenheitsnotiz für Mailprogramme an (ManageSieve, Port {}).",
                p.host.trim(),
                p.port
            ))
        };
        let addr = (p.host.trim(), p.port)
            .to_socket_addrs()
            .map_err(|_| unreachable())?
            .next()
            .ok_or_else(unreachable)?;
        let tcp =
            TcpStream::connect_timeout(&addr, Duration::from_secs(8)).map_err(|_| unreachable())?;
        tcp.set_read_timeout(Some(Duration::from_secs(25))).ok();
        tcp.set_write_timeout(Some(Duration::from_secs(25))).ok();
        let mut client = Client {
            stream: Stream::Plain(tcp),
            extensions: vec![],
        };
        let greeting = client.read_answer()?;
        if !greeting.ok {
            return Err(unreachable());
        }
        let starttls = client.take_capabilities(&greeting);
        if starttls {
            client.send("STARTTLS\r\n")?;
            let answer = client.read_answer()?;
            if !answer.ok {
                return Err(Mail42Error::Connection(
                    "Der Mailserver hat die Verschlüsselung abgelehnt.".into(),
                ));
            }
            let Stream::Plain(tcp) = std::mem::replace(&mut client.stream, Stream::Closed) else {
                unreachable!("vor STARTTLS ist die Verbindung unverschlüsselt")
            };
            let tls = native_tls::TlsConnector::new()
                .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?
                .connect(p.host.trim(), tcp)
                .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
            client.stream = Stream::Tls(Box::new(tls));
            // Nach dem Umschalten nennt der Server seine Fähigkeiten noch einmal.
            let again = client.read_answer()?;
            client.take_capabilities(&again);
        } else if p.security != Security::None {
            return Err(Mail42Error::Connection(
                "Der Mailserver bietet für die Abwesenheitsnotiz keine verschlüsselte Verbindung an."
                    .into(),
            ));
        }
        let login = base64::engine::general_purpose::STANDARD
            .encode(format!("\0{}\0{}", p.username, p.password));
        client.send(&format!("AUTHENTICATE \"PLAIN\" \"{login}\"\r\n"))?;
        let answer = client.read_answer()?;
        if !answer.ok {
            return Err(Mail42Error::Authentication(
                "Der Mailserver hat die Anmeldung für die Abwesenheitsnotiz abgelehnt.".into(),
            ));
        }
        // Manche Server nennen erst nach der Anmeldung alles, was sie können.
        if client.extensions.is_empty() {
            client.send("CAPABILITY\r\n")?;
            let caps = client.read_answer()?;
            client.take_capabilities(&caps);
        }
        Ok(client)
    }

    /// Merkt sich die Sieve-Erweiterungen und sagt, ob der Server STARTTLS anbietet.
    fn take_capabilities(&mut self, answer: &Answer) -> bool {
        let mut starttls = false;
        for line in &answer.lines {
            let Some(Token::Text(name)) = line.first() else {
                continue;
            };
            match name.to_uppercase().as_str() {
                "STARTTLS" => starttls = true,
                "SIEVE" => {
                    if let Some(Token::Text(list)) = line.get(1) {
                        self.extensions =
                            list.split_whitespace().map(|x| x.to_lowercase()).collect();
                    }
                }
                _ => {}
            }
        }
        starttls
    }

    pub(crate) fn can(&self, extension: &str) -> bool {
        self.extensions.iter().any(|x| x == extension)
    }

    fn send(&mut self, text: &str) -> Result<()> {
        self.stream.write_all(text.as_bytes())
    }

    /// Liest eine Zeile in Stücken: Atome, Text in Anführungszeichen und Literale (`{12}` + 12 Bytes).
    fn read_line(&mut self) -> Result<Vec<Token>> {
        let mut tokens = vec![];
        let mut raw: Vec<u8> = vec![];
        loop {
            let b = self.stream.read_byte()?;
            if b != b'\n' {
                raw.push(b);
                continue;
            }
            if raw.last() == Some(&b'\r') {
                raw.pop();
            }
            let line = String::from_utf8_lossy(&raw).to_string();
            raw.clear();
            let literal = split_tokens(&line, &mut tokens);
            match literal {
                None => return Ok(tokens),
                Some(n) => {
                    let mut data = Vec::with_capacity(n);
                    for _ in 0..n {
                        data.push(self.stream.read_byte()?);
                    }
                    tokens.push(Token::Text(String::from_utf8_lossy(&data).to_string()));
                    // Der Rest der Zeile (meist nur das Zeilenende) folgt direkt danach.
                }
            }
        }
    }

    fn read_answer(&mut self) -> Result<Answer> {
        let mut lines = vec![];
        loop {
            let line = self.read_line()?;
            if let Some(Token::Atom(first)) = line.first() {
                let status = first.to_uppercase();
                if matches!(status.as_str(), "OK" | "NO" | "BYE") {
                    let message = line
                        .iter()
                        .skip(1)
                        .filter_map(|t| match t {
                            Token::Text(t) => Some(t.clone()),
                            Token::Atom(_) => None,
                        })
                        .next_back()
                        .unwrap_or_default();
                    return Ok(Answer {
                        lines,
                        ok: status == "OK",
                        message,
                    });
                }
            }
            if lines.len() > 5000 {
                return Err(Mail42Error::Connection(
                    "Unerwartete Antwort des Mailservers.".into(),
                ));
            }
            lines.push(line);
        }
    }

    fn command(&mut self, text: &str, what: &str) -> Result<Answer> {
        self.send(text)?;
        let answer = self.read_answer()?;
        if !answer.ok {
            return Err(Mail42Error::Connection(if answer.message.is_empty() {
                format!("{what}: Der Mailserver hat abgelehnt.")
            } else {
                format!("{what}: {}", answer.message.trim())
            }));
        }
        Ok(answer)
    }

    /// Alle Skripte und der Name des aktiven (leer = keins).
    pub(crate) fn scripts(&mut self) -> Result<(Vec<String>, String)> {
        let answer = self.command("LISTSCRIPTS\r\n", "Skripte lesen")?;
        let mut names = vec![];
        let mut active = String::new();
        for line in answer.lines {
            let Some(Token::Text(name)) = line.first() else {
                continue;
            };
            if line
                .iter()
                .any(|t| matches!(t, Token::Atom(a) if a.eq_ignore_ascii_case("ACTIVE")))
            {
                active = name.clone();
            }
            names.push(name.clone());
        }
        Ok((names, active))
    }

    pub(crate) fn get(&mut self, name: &str) -> Result<String> {
        let answer = self.command(&format!("GETSCRIPT {}\r\n", quote(name)), "Skript lesen")?;
        Ok(answer
            .lines
            .into_iter()
            .flatten()
            .find_map(|t| match t {
                Token::Text(t) => Some(t),
                Token::Atom(_) => None,
            })
            .unwrap_or_default())
    }

    pub(crate) fn put(&mut self, name: &str, script: &str) -> Result<()> {
        let head = format!("PUTSCRIPT {} {{{}+}}\r\n", quote(name), script.len());
        self.send(&head)?;
        self.send(script)?;
        self.command("\r\n", "Abwesenheitsnotiz speichern")?;
        Ok(())
    }

    /// Leerer Name: kein Skript ist mehr aktiv.
    pub(crate) fn activate(&mut self, name: &str) -> Result<()> {
        self.command(
            &format!("SETACTIVE {}\r\n", quote(name)),
            "Abwesenheitsnotiz schalten",
        )?;
        Ok(())
    }

    pub(crate) fn logout(mut self) {
        let _ = self.send("LOGOUT\r\n");
    }
}

/// Zerlegt eine Zeile in Stücke. Endet sie mit einem Literal, kommt dessen Länge zurück.
fn split_tokens(line: &str, tokens: &mut Vec<Token>) -> Option<usize> {
    let chars: Vec<char> = line.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        match chars[i] {
            c if c.is_whitespace() => i += 1,
            '"' => {
                let mut text = String::new();
                i += 1;
                while i < chars.len() && chars[i] != '"' {
                    if chars[i] == '\\' && i + 1 < chars.len() {
                        i += 1;
                    }
                    text.push(chars[i]);
                    i += 1;
                }
                i += 1;
                tokens.push(Token::Text(text));
            }
            '{' => {
                let rest: String = chars[i + 1..].iter().collect();
                let digits: String = rest.chars().take_while(|c| c.is_ascii_digit()).collect();
                let tail = &rest[digits.len()..];
                if !digits.is_empty() && (tail == "}" || tail == "+}") {
                    return digits.parse().ok();
                }
                tokens.push(Token::Atom(chars[i..].iter().collect()));
                return None;
            }
            _ => {
                let start = i;
                while i < chars.len() && !chars[i].is_whitespace() {
                    i += 1;
                }
                tokens.push(Token::Atom(chars[start..i].iter().collect()));
            }
        }
    }
    None
}

// ---------- Das Skript ----------

fn valid_day(day: &str) -> bool {
    chrono::NaiveDate::parse_from_str(day, "%Y-%m-%d").is_ok()
}

/// Baut das Skript. `previous` ist ein fremdes Skript, das weiter gelten soll (leer = keins).
pub(crate) fn script(state: &OutOfOffice, addresses: &[String], previous: &str) -> String {
    let with_dates = !state.from_day.is_empty() || !state.until_day.is_empty();
    let mut require = vec!["vacation"];
    if with_dates {
        require.extend(["date", "relational"]);
    }
    if !previous.is_empty() {
        require.push("include");
    }
    let memo = serde_json::json!({
        "subject": state.subject,
        "text": state.text,
        "from": state.from_day,
        "until": state.until_day,
        "previous": previous,
    });
    let mut out = String::new();
    out.push_str("# Abwesenheitsnotiz von Mail42. Wird von Mail42 verwaltet, bitte nicht von Hand ändern.\r\n");
    out.push_str(&format!("{MARK}{memo}\r\n"));
    out.push_str(&format!(
        "require [{}];\r\n",
        require
            .iter()
            .map(|r| quote(r))
            .collect::<Vec<_>>()
            .join(", ")
    ));
    let subject = if state.subject.trim().is_empty() {
        "Abwesenheitsnotiz"
    } else {
        state.subject.trim()
    };
    let text = state
        .text
        .replace("\r\n", "\n")
        .replace('\r', "\n")
        .replace('\n', "\r\n");
    let mut vacation = format!("vacation :days 1 :subject {}", quote(subject));
    if !addresses.is_empty() {
        vacation.push_str(&format!(
            " :addresses [{}]",
            addresses
                .iter()
                .map(|a| quote(a))
                .collect::<Vec<_>>()
                .join(", ")
        ));
    }
    vacation.push_str(&format!(" {};", quote(&text)));
    if with_dates {
        let mut tests = vec![];
        if !state.from_day.is_empty() {
            tests.push(format!(
                "currentdate :value \"ge\" \"date\" {}",
                quote(&state.from_day)
            ));
        }
        if !state.until_day.is_empty() {
            tests.push(format!(
                "currentdate :value \"le\" \"date\" {}",
                quote(&state.until_day)
            ));
        }
        out.push_str(&format!(
            "if allof ({}) {{\r\n  {vacation}\r\n}}\r\n",
            tests.join(", ")
        ));
    } else {
        out.push_str(&format!("{vacation}\r\n"));
    }
    if !previous.is_empty() {
        out.push_str(&format!("include :personal {};\r\n", quote(previous)));
    }
    out
}

/// Liest aus unserem Skript wieder heraus, was eingestellt war, und welches Skript davor galt.
pub(crate) fn read_script(script: &str) -> (OutOfOffice, String) {
    let mut state = OutOfOffice::default();
    let mut previous = String::new();
    if let Some(memo) = script
        .lines()
        .find_map(|l| l.strip_prefix(MARK))
        .and_then(|j| serde_json::from_str::<serde_json::Value>(j.trim()).ok())
    {
        let text = |key: &str| memo[key].as_str().unwrap_or_default().to_string();
        state.subject = text("subject");
        state.text = text("text");
        state.from_day = text("from");
        state.until_day = text("until");
        previous = text("previous");
    }
    (state, previous)
}

fn check(state: &OutOfOffice) -> Result<()> {
    if state.active && state.text.trim().is_empty() {
        return Err(Mail42Error::InvalidInput(
            "Bitte einen Text für die Abwesenheitsnotiz schreiben.".into(),
        ));
    }
    for day in [&state.from_day, &state.until_day] {
        if !day.is_empty() && !valid_day(day) {
            return Err(Mail42Error::InvalidInput(
                "Das Datum ist nicht lesbar.".into(),
            ));
        }
    }
    if !state.from_day.is_empty() && !state.until_day.is_empty() && state.until_day < state.from_day
    {
        return Err(Mail42Error::InvalidInput(
            "Das Ende liegt vor dem Beginn.".into(),
        ));
    }
    Ok(())
}

/// Stand auf dem Server lesen.
pub(crate) fn load(p: &Params<'_>) -> Result<OutOfOffice> {
    let mut client = Client::connect(p)?;
    if !client.can("vacation") {
        client.logout();
        return Ok(OutOfOffice {
            hint: "Dein Mailserver kann keine automatischen Antworten.".into(),
            ..OutOfOffice::default()
        });
    }
    let (names, active) = client.scripts()?;
    let mut state = OutOfOffice::default();
    if names.iter().any(|n| n == SCRIPT) {
        state = read_script(&client.get(SCRIPT)?).0;
    }
    state.supported = true;
    state.active = active == SCRIPT;
    state.hint = "Die Notiz liegt auf dem Mailserver und antwortet auch, wenn Mail42 aus ist. Jeder Absender bekommt sie höchstens einmal am Tag.".into();
    client.logout();
    Ok(state)
}

/// Notiz speichern und ein- oder ausschalten.
pub(crate) fn save(p: &Params<'_>, state: &OutOfOffice, addresses: &[String]) -> Result<()> {
    check(state)?;
    let mut client = Client::connect(p)?;
    if !client.can("vacation") {
        return Err(Mail42Error::Connection(
            "Dein Mailserver kann keine automatischen Antworten.".into(),
        ));
    }
    let with_dates = !state.from_day.is_empty() || !state.until_day.is_empty();
    if with_dates && !(client.can("date") && client.can("relational")) {
        return Err(Mail42Error::Connection(
            "Dein Mailserver kann die Notiz nicht auf einen Zeitraum begrenzen. Bitte ohne Datum speichern und von Hand ein- und ausschalten.".into(),
        ));
    }
    let (names, active) = client.scripts()?;
    // Ein fremdes aktives Skript (Filter aus dem Webmail) bleibt erhalten.
    let mut previous = if names.iter().any(|n| n == SCRIPT) {
        read_script(&client.get(SCRIPT)?).1
    } else {
        String::new()
    };
    if !active.is_empty() && active != SCRIPT {
        previous = active.clone();
    }
    if !previous.is_empty() && !names.contains(&previous) {
        previous.clear();
    }
    if state.active && !previous.is_empty() && !client.can("include") {
        return Err(Mail42Error::Connection(format!(
            "Auf dem Mailserver ist schon das Skript „{previous}“ aktiv, und der Server kann beide nicht verbinden. Bitte die Abwesenheitsnotiz im Webmail einstellen."
        )));
    }
    let keep = if client.can("include") {
        previous.as_str()
    } else {
        ""
    };
    client.put(SCRIPT, &script(state, addresses, keep))?;
    if state.active {
        client.activate(SCRIPT)?;
    } else if active == SCRIPT {
        client.activate(&previous)?;
    }
    client.logout();
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn state() -> OutOfOffice {
        OutOfOffice {
            supported: true,
            hint: String::new(),
            active: true,
            subject: "Bin im Urlaub".into(),
            text:
                "Guten Tag,\nich bin bis 6. Januar nicht da.\nIn dringenden Fällen: \"Zentrale\"."
                    .into(),
            from_day: "2026-12-20".into(),
            until_day: "2027-01-06".into(),
        }
    }

    #[test]
    fn script_is_written_and_read_back() {
        let s = script(&state(), &["kai@test.example".into()], "roundcube");
        assert!(s.contains("require [\"vacation\", \"date\", \"relational\", \"include\"];"));
        assert!(s.contains("currentdate :value \"ge\" \"date\" \"2026-12-20\""));
        assert!(s.contains(":subject \"Bin im Urlaub\""));
        assert!(s.contains(":addresses [\"kai@test.example\"]"));
        assert!(s.contains("\\\"Zentrale\\\""));
        assert!(s.contains("include :personal \"roundcube\";"));
        let (back, previous) = read_script(&s);
        assert_eq!(previous, "roundcube");
        assert_eq!(back.subject, "Bin im Urlaub");
        assert_eq!(back.text, state().text);
        assert_eq!(back.until_day, "2027-01-06");
        // Ohne Zeitraum und ohne fremdes Skript bleibt es bei „vacation“.
        let plain = script(
            &OutOfOffice {
                from_day: String::new(),
                until_day: String::new(),
                ..state()
            },
            &[],
            "",
        );
        assert!(plain.contains("require [\"vacation\"];"));
        assert!(!plain.contains("allof"));
    }

    #[test]
    fn answers_are_split_into_tokens() {
        let mut tokens = vec![];
        assert_eq!(
            split_tokens("\"mail42-abwesenheit\" ACTIVE", &mut tokens),
            None
        );
        assert_eq!(
            tokens,
            vec![
                Token::Text("mail42-abwesenheit".into()),
                Token::Atom("ACTIVE".into())
            ]
        );
        let mut tokens = vec![];
        assert_eq!(split_tokens("{218}", &mut tokens), Some(218));
        let mut tokens = vec![];
        assert_eq!(
            split_tokens("NO (QUOTA) \"zu \\\"viel\\\"\"", &mut tokens),
            None
        );
        assert_eq!(tokens.last(), Some(&Token::Text("zu \"viel\"".into())));
    }

    #[test]
    fn nonsense_is_rejected() {
        let mut s = state();
        s.until_day = "2026-12-01".into();
        assert!(check(&s).is_err());
        s.until_day = "bald".into();
        assert!(check(&s).is_err());
        let mut s = state();
        s.text = "  ".into();
        assert!(check(&s).is_err());
        s.active = false;
        assert!(check(&s).is_ok());
    }

    /// Probe gegen einen echten Server (Dovecot mit Pigeonhole):
    /// `MAIL42_TEST_SIEVE=127.0.0.1:4190:kai@test.example:geheim cargo test -p mail42-core --lib sieve -- --ignored`
    #[test]
    #[ignore]
    fn round_trip_against_a_real_server() {
        let spec = std::env::var("MAIL42_TEST_SIEVE").expect("MAIL42_TEST_SIEVE");
        let parts: Vec<&str> = spec.split(':').collect();
        let p = Params {
            host: parts[0],
            port: parts[1].parse().unwrap(),
            security: Security::None,
            username: parts[2],
            password: parts[3],
        };
        // Ein fremdes Filterskript ist schon aktiv und muss alles überleben.
        let mut c = Client::connect(&p).unwrap();
        c.put("webmail", "require [\"fileinto\"];\r\nif header :contains \"subject\" \"Rechnung\" { fileinto \"INBOX\"; }\r\n").unwrap();
        c.activate("webmail").unwrap();
        c.logout();

        let before = load(&p).unwrap();
        assert!(before.supported && !before.active);

        save(&p, &state(), &[parts[2].to_string()]).unwrap();
        let on = load(&p).unwrap();
        assert!(on.active);
        assert_eq!(on.subject, "Bin im Urlaub");
        assert_eq!(on.text, state().text);
        assert_eq!(on.from_day, "2026-12-20");
        let mut c = Client::connect(&p).unwrap();
        let (names, active) = c.scripts().unwrap();
        assert_eq!(active, SCRIPT);
        assert!(names.contains(&"webmail".to_string()));
        assert!(c
            .get(SCRIPT)
            .unwrap()
            .contains("include :personal \"webmail\";"));
        c.logout();

        // Abschalten: Der Text bleibt für das nächste Mal, das fremde Skript gilt wieder.
        save(
            &p,
            &OutOfOffice {
                active: false,
                ..state()
            },
            &[],
        )
        .unwrap();
        let off = load(&p).unwrap();
        assert!(!off.active);
        assert_eq!(off.text, state().text);
        let mut c = Client::connect(&p).unwrap();
        assert_eq!(c.scripts().unwrap().1, "webmail");
        c.logout();

        let wrong = Params {
            password: "falsch",
            ..p
        };
        assert!(matches!(load(&wrong), Err(Mail42Error::Authentication(_))));
    }
}
