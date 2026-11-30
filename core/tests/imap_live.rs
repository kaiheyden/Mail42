//! Abgleich gegen einen echten IMAP-Server.
//!
//! Läuft nur, wenn `MAIL42_TEST_IMAP=host:port:benutzer:passwort` gesetzt ist
//! (unverschlüsselt, nur für einen lokalen Testserver). In der CI startet dafür
//! ein Dovecot, siehe `scripts/test-imap-server.sh`.

use mail42_core::{ImapAccountSettings, Mail42Error, MailEngine, Security};

struct Server {
    host: String,
    port: u16,
    user: String,
    pass: String,
}

fn server() -> Option<Server> {
    let v = std::env::var("MAIL42_TEST_IMAP").ok()?;
    let p: Vec<&str> = v.splitn(4, ':').collect();
    Some(Server {
        host: p[0].into(),
        port: p[1].parse().ok()?,
        user: p[2].into(),
        pass: p[3].into(),
    })
}

fn session(s: &Server) -> imap::Session<imap::Connection> {
    imap::ClientBuilder::new(&s.host, s.port)
        .mode(imap::ConnectionMode::Plaintext)
        .connect()
        .unwrap()
        .login(&s.user, &s.pass)
        .map_err(|(e, _)| e)
        .unwrap()
}

fn mail(from: &str, to: &str, subject: &str, body: &str) -> Vec<u8> {
    format!(
        "From: {from}\r\nTo: {to}\r\nSubject: {subject}\r\nDate: Mon, 30 Nov 2026 10:00:00 +0100\r\n\
Content-Type: text/plain; charset=utf-8\r\n\r\n{body}\r\n"
    )
    .into_bytes()
}

fn settings(s: &Server, password: &str) -> ImapAccountSettings {
    ImapAccountSettings {
        name: "Test".into(),
        email: s.user.clone(),
        imap_host: s.host.clone(),
        imap_port: s.port,
        imap_security: Security::None,
        username: s.user.clone(),
        password: password.into(),
        smtp_host: s.host.clone(),
        smtp_port: 25,
        smtp_security: Security::None,
    }
}

#[test]
fn sync_against_real_server() {
    let Some(s) = server() else {
        eprintln!("MAIL42_TEST_IMAP nicht gesetzt – übersprungen");
        return;
    };

    // Postfach leeren und mit Testmails füllen.
    let mut imap = session(&s);
    for folder in ["INBOX", "Sent"] {
        imap.select(folder).unwrap();
        imap.store("1:*", "+FLAGS (\\Deleted)").ok();
        imap.expunge().ok();
    }
    imap.append(
        "INBOX",
        &mail(
            "Anna <anna@kunde.example>",
            &s.user,
            "Angebot",
            "Bitte bis Freitag.",
        ),
    )
    .finish()
    .unwrap();
    imap.append(
        "INBOX",
        &mail(
            "Bernd <bernd@x.example>",
            &s.user,
            "Gelesen",
            "schon gesehen",
        ),
    )
    .flag(imap::types::Flag::Seen)
    .finish()
    .unwrap();
    imap.append(
        "INBOX",
        &mail("news@x.example", &s.user, "Rechnung 42", "Betrag 10 EUR"),
    )
    .finish()
    .unwrap();
    let big = format!("{}\r\n", "A".repeat(76)).repeat(40_000); // ~3 MB → wird erst beim Öffnen geladen
    imap.append(
        "INBOX",
        &mail("Carla <carla@x.example>", &s.user, "Große Datei", &big),
    )
    .finish()
    .unwrap();
    imap.append(
        "Sent",
        &mail(
            &s.user,
            "Anna <anna@kunde.example>",
            "Termin",
            "Passt Donnerstag?",
        ),
    )
    .flag(imap::types::Flag::Seen)
    .finish()
    .unwrap();

    imap.create("Projekte").ok();
    imap.create("Projekte/Alt").ok();
    imap.create("INBOX/Kunden").ok();

    let dir = tempfile::tempdir().unwrap();
    let engine = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();

    // Falsches Passwort wird erkannt, nichts wird gespeichert.
    match engine.add_imap_account(settings(&s, "falsch")) {
        Err(Mail42Error::Authentication(_)) => {}
        other => panic!("Anmeldefehler erwartet, bekam {other:?}"),
    }
    assert!(engine.accounts().unwrap().is_empty());

    engine.add_imap_account(settings(&s, &s.pass)).unwrap();
    let report = engine.sync_all();
    assert!(report.errors.is_empty(), "{:?}", report.errors);
    assert_eq!(report.new_messages, 5);

    // Ordner mit deutschen Namen und Rollen.
    let sidebar = engine.sidebar().unwrap();
    let titles: Vec<String> = sidebar[1].items.iter().map(|i| i.title.clone()).collect();
    assert_eq!(titles.first().map(String::as_str), Some("Posteingang"));
    assert!(titles.contains(&"Gesendet".to_string()), "{titles:?}");
    assert!(titles.contains(&"Papierkorb".to_string()), "{titles:?}");

    // Eigene Ordner hängen aufklappbar unter dem Posteingang bzw. ihrem Elternordner.
    let items = &sidebar[1].items;
    let find = |t: &str| {
        items
            .iter()
            .find(|i| i.title == t)
            .unwrap_or_else(|| panic!("{t} fehlt in {titles:?}"))
    };
    let inbox_key = find("Posteingang").key.clone();
    assert_eq!(find("Projekte").parent_key, inbox_key);
    assert_eq!(find("Kunden").parent_key, inbox_key);
    assert_eq!(find("Alt").parent_key, find("Projekte").key);
    assert_eq!(find("Gesendet").parent_key, "");

    let inbox = engine.messages("all-inboxes".into(), None).unwrap();
    assert_eq!(inbox.len(), 4);
    let anna = inbox.iter().find(|m| m.subject == "Angebot").unwrap();
    assert!(anna.unread);
    assert!(
        !inbox
            .iter()
            .find(|m| m.subject == "Gelesen")
            .unwrap()
            .unread
    );

    // Anna wurde vorher angeschrieben → „Wartet auf Antwort“.
    let waiting = engine.messages("smart:waiting".into(), None).unwrap();
    assert!(waiting.iter().any(|m| m.subject == "Angebot"));

    // Große Mail: wird beim Öffnen nachgeladen.
    let large = inbox.iter().find(|m| m.subject == "Große Datei").unwrap();
    let detail = engine.message(large.id, false).unwrap();
    assert!(detail.plain_text.len() > 2_000_000);

    // Gelesen-Markierung geht zum Server.
    engine.set_read(anna.id, true).unwrap();
    engine.set_flagged(anna.id, true).unwrap();
    let pushed = engine.push_changes();
    assert!(pushed.errors.is_empty(), "{:?}", pushed.errors);
    imap.select("INBOX").unwrap();
    let uids = imap.uid_search("SUBJECT Angebot").unwrap();
    let uid = *uids.iter().next().unwrap();
    let fetched = imap.uid_fetch(uid.to_string(), "FLAGS").unwrap();
    let flags = fetched.iter().next().unwrap().flags().to_vec();
    assert!(flags.contains(&imap::types::Flag::Seen), "{flags:?}");
    assert!(flags.contains(&imap::types::Flag::Flagged), "{flags:?}");

    // Auf dem Server gelesen/gelöscht → nach dem Abgleich auch lokal.
    let bernd = imap.uid_search("SUBJECT Gelesen").unwrap();
    imap.uid_store(
        bernd.iter().next().unwrap().to_string(),
        "+FLAGS (\\Deleted)",
    )
    .unwrap();
    imap.expunge().unwrap();
    let news = imap.uid_search("SUBJECT Rechnung").unwrap();
    imap.uid_store(news.iter().next().unwrap().to_string(), "+FLAGS (\\Seen)")
        .unwrap();
    imap.append(
        "INBOX",
        &mail("Dora <dora@x.example>", &s.user, "Neu", "Hallo"),
    )
    .finish()
    .unwrap();

    let report = engine.sync_all();
    assert!(report.errors.is_empty(), "{:?}", report.errors);
    assert_eq!(report.new_messages, 1);
    let inbox = engine.messages("all-inboxes".into(), None).unwrap();
    assert_eq!(inbox.len(), 4);
    assert!(!inbox.iter().any(|m| m.subject == "Gelesen"));
    assert!(
        !inbox
            .iter()
            .find(|m| m.subject == "Rechnung 42")
            .unwrap()
            .unread
    );
    assert!(
        inbox
            .iter()
            .find(|m| m.subject == "Angebot")
            .unwrap()
            .flagged
    );
    let _ = imap.logout();
}
