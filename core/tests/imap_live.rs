//! Abgleich gegen einen echten IMAP-Server.
//!
//! Läuft nur, wenn `MAIL42_TEST_IMAP=host:port:benutzer:passwort` gesetzt ist
//! (unverschlüsselt, nur für einen lokalen Testserver). In der CI startet dafür
//! ein Dovecot, siehe `scripts/test-imap-server.sh`.

use mail42_core::{ImapAccountSettings, Mail42Error, MailEngine, Security, WorkState};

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
    // Immer gestern: „Wartet auf Antwort“ zählt nur die letzten 14 Tage, ein festes Datum veraltet.
    let date = (chrono::Utc::now() - chrono::Duration::days(1)).to_rfc2822();
    format!(
        "From: {from}\r\nTo: {to}\r\nSubject: {subject}\r\nDate: {date}\r\n\
Content-Type: text/plain; charset=utf-8\r\n\r\n{body}\r\n"
    )
    .into_bytes()
}

/// Winziger Postausgangsserver für den Test: nimmt jede Mail an und reicht sie durch den Kanal.
fn smtp_sink() -> (u16, std::sync::mpsc::Receiver<(Vec<String>, String)>) {
    use std::io::{BufRead, BufReader, Write};
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let Ok(mut stream) = stream else { continue };
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let _ = stream.write_all(b"220 mock ESMTP\r\n");
            let mut rcpt = vec![];
            let mut line = String::new();
            loop {
                line.clear();
                if reader.read_line(&mut line).unwrap_or(0) == 0 {
                    break;
                }
                let upper = line.to_uppercase();
                let reply: &[u8] = if upper.starts_with("EHLO") {
                    b"250-mock\r\n250-AUTH PLAIN LOGIN\r\n250 8BITMIME\r\n"
                } else if upper.starts_with("AUTH") {
                    b"235 ok\r\n"
                } else if upper.starts_with("RCPT TO") {
                    rcpt.push(line.trim().to_string());
                    b"250 ok\r\n"
                } else if upper.starts_with("DATA") {
                    let _ = stream.write_all(b"354 go\r\n");
                    let mut data = String::new();
                    loop {
                        line.clear();
                        if reader.read_line(&mut line).unwrap_or(0) == 0 || line == ".\r\n" {
                            break;
                        }
                        data.push_str(&line);
                    }
                    let _ = tx.send((std::mem::take(&mut rcpt), data));
                    b"250 ok\r\n"
                } else if upper.starts_with("QUIT") {
                    let _ = stream.write_all(b"221 bye\r\n");
                    break;
                } else {
                    b"250 ok\r\n"
                };
                let _ = stream.write_all(reply);
            }
        }
    });
    (port, rx)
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

/// Papierkorb des Testservers, so wie ihn IMAP auf der Leitung nennt (modifiziertes UTF-7).
const TRASH: &str = "Gel&APY-schte Elemente";

#[test]
fn sync_against_real_server() {
    let Some(s) = server() else {
        eprintln!("MAIL42_TEST_IMAP nicht gesetzt – übersprungen");
        return;
    };

    // Postfach leeren und mit Testmails füllen.
    let mut imap = session(&s);
    imap.delete("Archive").ok();
    for folder in ["INBOX", "Sent", TRASH, "Projekte"] {
        if imap.select(folder).is_err() {
            continue;
        }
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

    let (smtp_port, outbox) = smtp_sink();
    let mut account = settings(&s, &s.pass);
    account.name = "Kai Test".into();
    account.smtp_host = "127.0.0.1".into();
    account.smtp_port = smtp_port;
    engine.add_imap_account(account).unwrap();
    let report = engine.sync_all();
    assert!(report.errors.is_empty(), "{:?}", report.errors);
    assert_eq!(report.new_messages, 5);

    // Das Konto heißt nach dem Anbieter und lässt sich umbenennen.
    let acc = engine.accounts().unwrap().remove(0);
    assert_eq!(acc.label, "Test");
    assert_eq!(acc.name, "Kai Test");
    engine
        .set_account_look(acc.id, "Klug".into(), String::new())
        .unwrap();
    assert_eq!(engine.sidebar().unwrap()[1].title, "Klug");
    engine
        .set_account_look(acc.id, " ".into(), String::new())
        .unwrap();
    assert_eq!(engine.accounts().unwrap()[0].label, "Test");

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
    let waiting = engine.messages("smart:reply".into(), None).unwrap();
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

    // ---------- Löschen, Archivieren, Verschieben ----------
    let count = |imap: &mut imap::Session<imap::Connection>, folder: &str, subject: &str| {
        imap.select(folder).unwrap();
        imap.uid_search(format!("SUBJECT \"{subject}\""))
            .unwrap()
            .len()
    };
    let id_of = |subject: &str| {
        inbox
            .iter()
            .find(|m| m.subject == subject)
            .unwrap_or_else(|| panic!("{subject} fehlt"))
            .id
    };
    let subjects = |key: &str| -> Vec<String> {
        engine
            .messages(key.into(), None)
            .unwrap()
            .into_iter()
            .map(|m| m.subject)
            .collect()
    };
    let key_of = |title: &str| {
        engine.sidebar().unwrap()[1]
            .items
            .iter()
            .find(|i| i.title == title)
            .unwrap_or_else(|| panic!("{title} fehlt"))
            .key
            .clone()
    };

    // Löschen: lokal sofort weg, auf dem Server erst nach der Bedenkzeit.
    let out = engine.delete_messages(vec![id_of("Neu")]).unwrap();
    assert_eq!(out.ids.len(), 1);
    assert!(!subjects("all-inboxes").contains(&"Neu".to_string()));
    assert!(subjects(&key_of("Papierkorb")).contains(&"Neu".to_string()));
    assert!(engine.push_changes().errors.is_empty());
    assert_eq!(count(&mut imap, "INBOX", "Neu"), 1, "Bedenkzeit läuft noch");
    // Ein Abgleich in der Bedenkzeit holt die Mail nicht doppelt zurück.
    assert!(engine.sync_all().errors.is_empty());
    assert!(!subjects("all-inboxes").contains(&"Neu".to_string()));
    // Rückgängig: wieder im Eingang, auf dem Server ist nie etwas passiert.
    assert_eq!(engine.undo_move(out.ids.clone()).unwrap(), 1);
    assert!(subjects("all-inboxes").contains(&"Neu".to_string()));
    assert!(engine.flush_changes().errors.is_empty());
    assert_eq!(count(&mut imap, "INBOX", "Neu"), 1);

    // Jetzt wirklich löschen.
    engine.delete_messages(vec![id_of("Neu")]).unwrap();
    let r = engine.flush_changes();
    assert!(r.errors.is_empty(), "{:?}", r.errors);
    assert_eq!(count(&mut imap, "INBOX", "Neu"), 0);
    assert_eq!(count(&mut imap, TRASH, "Neu"), 1);
    let trash = key_of("Papierkorb");
    let in_trash = engine.messages(trash.clone(), None).unwrap();
    assert_eq!(in_trash.iter().filter(|m| m.subject == "Neu").count(), 1);
    // Die Mail im Papierkorb lässt sich weiter öffnen (echte Server-Nummer).
    let neu = in_trash.iter().find(|m| m.subject == "Neu").unwrap().id;
    assert!(engine
        .message(neu, false)
        .unwrap()
        .plain_text
        .contains("Hallo"));

    // Im Papierkorb löschen = endgültig.
    engine.delete_messages(vec![neu]).unwrap();
    assert!(engine.flush_changes().errors.is_empty());
    assert_eq!(count(&mut imap, TRASH, "Neu"), 0);
    assert!(!subjects(&trash).contains(&"Neu".to_string()));

    // Archivieren: der Ordner fehlt auf dem Server und wird angelegt.
    engine.archive_messages(vec![id_of("Rechnung 42")]).unwrap();
    let r = engine.flush_changes();
    assert!(r.errors.is_empty(), "{:?}", r.errors);
    assert_eq!(count(&mut imap, "INBOX", "Rechnung 42"), 0);
    assert_eq!(count(&mut imap, "Archive", "Rechnung 42"), 1);
    assert_eq!(subjects(&key_of("Archiv")), vec!["Rechnung 42".to_string()]);

    // Mehrere auf einmal in einen eigenen Ordner; die große, noch ungeladene Mail ist dabei.
    let projekte = key_of("Projekte");
    let out = engine
        .move_messages(
            vec![id_of("Angebot"), id_of("Große Datei")],
            projekte.clone(),
        )
        .unwrap();
    assert_eq!(out.ids.len(), 2);
    let r = engine.flush_changes();
    assert!(r.errors.is_empty(), "{:?}", r.errors);
    assert_eq!(count(&mut imap, "Projekte", "Angebot"), 1);
    assert_eq!(count(&mut imap, "INBOX", "Angebot"), 0);
    let moved = engine.messages(projekte, None).unwrap();
    assert_eq!(moved.len(), 2);
    // Markierungen wandern mit.
    assert!(
        moved
            .iter()
            .find(|m| m.subject == "Angebot")
            .unwrap()
            .flagged
    );
    assert!(subjects("all-inboxes").is_empty());

    // Ein voller Abgleich danach ändert nichts mehr.
    let report = engine.sync_all();
    assert!(report.errors.is_empty(), "{:?}", report.errors);
    assert_eq!(report.new_messages, 0);
    assert!(subjects("all-inboxes").is_empty());

    // ---------- Antworten und Senden ----------
    let angebot = moved.iter().find(|m| m.subject == "Angebot").unwrap().id;
    let mut draft = engine.reply_draft(angebot, false).unwrap();
    assert_eq!(draft.to, "Anna <anna@kunde.example>");
    assert_eq!(draft.subject, "AW: Angebot");
    assert!(draft.history_text.contains("Bitte bis Freitag."));
    draft.body = "Passt, das Angebot kommt morgen.\n\nViele Grüße\nKai".into();
    let dir_files = tempfile::tempdir().unwrap();
    let file = dir_files.path().join("Angebot 42.txt");
    std::fs::write(&file, "Summe: 42 EUR").unwrap();
    draft.attachments.push(mail42_core::DraftAttachment {
        name: "Angebot 42.txt".into(),
        path: file.to_string_lossy().into_owned(),
        original_index: -1,
        size_label: String::new(),
    });
    let sent = engine.send(draft).unwrap();
    assert_eq!(sent.message, "Gesendet an Anna");
    assert_eq!(sent.warning, "");
    let (rcpt, data) = outbox
        .recv_timeout(std::time::Duration::from_secs(5))
        .unwrap();
    assert_eq!(rcpt.len(), 1);
    assert!(rcpt[0].contains("anna@kunde.example"), "{rcpt:?}");
    assert!(data.contains("Subject: AW: Angebot"), "{data}");
    assert!(data.contains("Kai Test"), "{data}");
    assert!(
        data.contains("Angebot 42.txt")
            || data.contains("Angebot=2042")
            || data.contains("Angebot%2042"),
        "{data}"
    );
    // Kopie liegt in „Gesendet“, die Ursprungsmail ist beantwortet, lokal wie auf dem Server.
    assert_eq!(count(&mut imap, "Sent", "AW: Angebot"), 1);
    imap.select("Projekte").unwrap();
    let uids = imap.uid_search("SUBJECT Angebot").unwrap();
    let fetched = imap
        .uid_fetch(uids.iter().next().unwrap().to_string(), "FLAGS")
        .unwrap();
    let flags = fetched.iter().next().unwrap().flags().to_vec();
    assert!(flags.contains(&imap::types::Flag::Answered), "{flags:?}");
    assert!(subjects(&key_of("Gesendet")).contains(&"AW: Angebot".to_string()));
    let again = engine.messages(key_of("Projekte"), None).unwrap();
    assert!(
        again
            .iter()
            .find(|m| m.subject == "Angebot")
            .unwrap()
            .answered
    );
    // Die gesendete Mail enthält den Verlauf und den Anhang.
    let copy = engine
        .messages(key_of("Gesendet"), None)
        .unwrap()
        .into_iter()
        .find(|m| m.subject == "AW: Angebot")
        .unwrap();
    let detail = engine.message(copy.id, false).unwrap();
    assert!(detail
        .plain_text
        .contains("Passt, das Angebot kommt morgen."));
    assert!(detail.plain_text.contains("Bitte bis Freitag."));
    assert_eq!(detail.attachments.len(), 1);
    assert_eq!(detail.attachments[0].name, "Angebot 42.txt");

    // Fehlt der Empfänger, geht nichts raus.
    let mut empty = engine.new_draft(0).unwrap();
    empty.subject = "Ohne Empfänger".into();
    assert!(matches!(
        engine.send(empty),
        Err(Mail42Error::InvalidInput(_))
    ));
    // ---------- Entwürfe auf dem Server ----------
    let mut note = engine.new_draft(0).unwrap();
    note.subject = "Entwurf Eins".into();
    note.body = "Noch nicht fertig.".into();
    let saved = engine.save_draft(note).unwrap();
    assert!(saved.draft_id != 0);
    assert!(engine.is_draft(saved.draft_id));
    assert_eq!(count(&mut imap, "Drafts", "Entwurf Eins"), 1);
    // Weiterschreiben und erneut speichern ersetzt die alte Fassung auf dem Server.
    let mut again = engine.edit_draft(saved.draft_id).unwrap();
    assert_eq!(again.body, "Noch nicht fertig.");
    again.subject = "Entwurf Zwei".into();
    again.to = "anna@kunde.example".into();
    let second = engine.save_draft(again).unwrap();
    assert_eq!(count(&mut imap, "Drafts", "Entwurf Eins"), 0);
    assert_eq!(count(&mut imap, "Drafts", "Entwurf Zwei"), 1);
    // Senden räumt den Entwurf weg.
    let to_send = engine.edit_draft(second.draft_id).unwrap();
    assert_eq!(engine.send(to_send).unwrap().warning, "");
    let (_, data) = outbox
        .recv_timeout(std::time::Duration::from_secs(5))
        .unwrap();
    assert!(data.contains("Subject: Entwurf Zwei"), "{data}");
    assert_eq!(count(&mut imap, "Drafts", "Entwurf Zwei"), 0);
    assert!(!engine.is_draft(second.draft_id));

    // Adressvorschläge aus dem bisherigen Verkehr.
    assert!(engine
        .suggest_contacts("ann".into())
        .iter()
        .any(|c| c.contains("anna@kunde.example")));
    // Gemeinsames Postfach: Kategorie und Bearbeitungsstand liegen als Schlüsselwörter am Server.
    imap.append(
        "INBOX",
        &mail(
            "Info <kunde@x.example>",
            &s.user,
            "Anfrage Wartung",
            "Hallo",
        ),
    )
    .finish()
    .unwrap();
    assert!(engine.sync_all().errors.is_empty());
    let subject = "Anfrage Wartung".to_string();
    let query = format!("SUBJECT \"{subject}\"");
    let keywords = |imap: &mut imap::Session<imap::Connection>| -> Vec<String> {
        imap.select("INBOX").unwrap();
        let uid = *imap.uid_search(&query).unwrap().iter().next().unwrap();
        let fetched = imap.uid_fetch(uid.to_string(), "FLAGS").unwrap();
        fetched
            .iter()
            .next()
            .unwrap()
            .flags()
            .iter()
            .filter_map(|f| match f {
                imap::types::Flag::Custom(c) => Some(c.to_string()),
                _ => None,
            })
            .collect()
    };
    let invoice = |engine: &MailEngine| {
        engine
            .messages("all-inboxes".into(), None)
            .unwrap()
            .into_iter()
            .find(|m| m.subject == subject)
            .unwrap()
    };
    let id = invoice(&engine).id;
    engine.set_team_name("Simone Müller".into()).unwrap();
    engine
        .set_category(vec![id], "Büro Süd".into(), true)
        .unwrap();
    engine
        .set_work_state(vec![id], WorkState::InProgress)
        .unwrap();
    let pushed = engine.push_changes();
    assert!(pushed.errors.is_empty(), "{:?}", pushed.errors);
    let on_server = keywords(&mut imap);
    for expected in [
        "B=C3=BCro_S=C3=BCd",
        "m42.stand.inarbeit",
        "m42.von.Simone_M=C3=BCller",
    ] {
        assert!(
            on_server.iter().any(|k| k.eq_ignore_ascii_case(expected)),
            "{expected} fehlt: {on_server:?}"
        );
    }
    // Nach dem Abgleich steht alles noch da, lesbar.
    assert!(engine.sync_all().errors.is_empty());
    let row = invoice(&engine);
    assert!(
        row.categories.iter().any(|c| c.name == "Büro Süd"),
        "{:?}",
        row.categories
    );
    assert_eq!(row.work_state, WorkState::InProgress);
    assert_eq!(row.handler, "Simone Müller");
    assert!(row.handled_by_me);

    // Ein Kollege übernimmt an seinem Rechner: Das kommt hier an und warnt vor doppelter Antwort.
    let uid = *imap.uid_search(&query).unwrap().iter().next().unwrap();
    imap.uid_store(uid.to_string(), "-FLAGS (m42.von.Simone_M=C3=BCller)")
        .unwrap();
    imap.uid_store(uid.to_string(), "+FLAGS (m42.von.Kai)")
        .unwrap();
    assert!(engine.sync_all().errors.is_empty());
    let row = invoice(&engine);
    assert_eq!(row.handler, "Kai");
    assert!(!row.handled_by_me);
    assert_eq!(
        engine.reply_warning(id).unwrap(),
        "Kai bearbeitet diese Mail gerade."
    );

    // Wieder offen und Kategorie weg: Die Schlüsselwörter verschwinden vom Server.
    engine.set_work_state(vec![id], WorkState::Open).unwrap();
    engine
        .set_category(vec![id], "Büro Süd".into(), false)
        .unwrap();
    assert!(engine.push_changes().errors.is_empty());
    let on_server = keywords(&mut imap);
    assert!(
        !on_server
            .iter()
            .any(|k| k.to_lowercase().starts_with("m42.") || k.contains("ro_S")),
        "{on_server:?}"
    );
    let _ = imap.logout();

    // Push: Während Mail42 wartet (IDLE), kommt eine Mail an. Das Warten endet sofort mit „ja“.
    let engine = engine; // schon ein Arc
    let waiter = {
        let engine = engine.clone();
        std::thread::spawn(move || {
            let started = std::time::Instant::now();
            (engine.wait_for_mail(120), started.elapsed())
        })
    };
    std::thread::sleep(std::time::Duration::from_secs(3));
    let mut imap = session(&s);
    imap.append(
        "INBOX",
        &mail("Push <push@kunde.example>", &s.user, "Sofort da", "Hallo"),
    )
    .finish()
    .unwrap();
    let (changed, took) = waiter.join().unwrap();
    assert!(changed);
    assert!(took < std::time::Duration::from_secs(30), "{took:?}");
    // Und aufhören lässt es sich auch.
    let waiter = {
        let engine = engine.clone();
        std::thread::spawn(move || engine.wait_for_mail(120))
    };
    std::thread::sleep(std::time::Duration::from_secs(2));
    let stopped = std::time::Instant::now();
    engine.stop_waiting();
    assert!(!waiter.join().unwrap());
    assert!(stopped.elapsed() < std::time::Duration::from_secs(25));
    let _ = imap.logout();
}

/// Push: Eine neue Mail im Posteingang beendet das Warten sofort (Kai, 11.12.2026: Mails müssen sofort da sein).
#[test]
fn idle_reports_new_mail_at_once() {
    let Some(s) = server() else { return };
    let dir = tempfile::tempdir().unwrap();
    let engine = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    engine.add_imap_account(settings(&s, &s.pass)).unwrap();
    engine.sync_all();
    let waiter = {
        let e = engine.clone();
        std::thread::spawn(move || {
            let t = std::time::Instant::now();
            let changed = e.clone().wait_for_mail_every(120, 90);
            (changed, t.elapsed())
        })
    };
    std::thread::sleep(std::time::Duration::from_secs(3));
    let mut sess = session(&s);
    sess.append("INBOX", &mail("a@b.de", "kai@test.example", "Push-Test", "Hallo")).finish().unwrap();
    let _ = sess.logout();
    let (changed, took) = waiter.join().unwrap();
    eprintln!("IDLE: changed={changed} nach {took:?}");
    assert!(changed);
    assert!(took < std::time::Duration::from_secs(10), "zu langsam: {took:?}");
}

/// Abbrechen wirkt sofort, auch mitten in einem langen IDLE-Abschnitt.
#[test]
fn idle_stops_at_once() {
    let Some(s) = server() else { return };
    let dir = tempfile::tempdir().unwrap();
    let engine = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    engine.add_imap_account(settings(&s, &s.pass)).unwrap();
    let e = engine.clone();
    let waiter = std::thread::spawn(move || {
        let t = std::time::Instant::now();
        (e.clone().wait_for_mail_every(600, 300), t.elapsed())
    });
    std::thread::sleep(std::time::Duration::from_secs(2));
    engine.stop_waiting();
    let (changed, took) = waiter.join().unwrap();
    assert!(!changed);
    assert!(took < std::time::Duration::from_secs(4), "zu langsam: {took:?}");
}

/// Kai 12.12.2026: Deep Thought legt Ordner an, auch mit Umlauten und als Unterordner.
#[test]
fn creates_folders_on_the_server() {
    let Some(s) = server() else { return };
    let dir = tempfile::tempdir().unwrap();
    let engine = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    engine.add_imap_account(settings(&s, &s.pass)).unwrap();
    engine.sync_all();
    let account = engine.accounts().unwrap()[0].id;
    let name = format!("Bürokram {}", std::process::id());
    let key = engine.create_folder(account, name.clone(), String::new()).unwrap();
    let sub = engine.create_folder(account, "Lieferanten".into(), key.clone()).unwrap();
    assert_ne!(key, sub);
    assert_eq!(engine.create_folder(account, name.clone(), String::new()).unwrap(), key);
    let mut imap = session(&s);
    let names: Vec<String> = imap.list(Some(""), Some("*")).unwrap().iter().map(|n| n.name().to_string()).collect();
    let _ = imap.logout();
    assert!(names.iter().any(|n| n.starts_with("B&APw-rokram") || n.starts_with("INBOX.B&APw-rokram")), "{names:?}");
    assert!(names.iter().any(|n| n.contains("rokram") && n.ends_with("Lieferanten")), "{names:?}");
}

/// Kai 12.12.2026: Volltextsuche auch für ältere Mails, deren Text nicht auf dem Gerät liegt (Server-Suche).
#[test]
fn finds_old_mails_by_their_text_on_the_server() {
    let Some(s) = server() else { return };
    let word = format!("Darmspiegelung{}", std::process::id());
    let mut imap = session(&s);
    imap.append("INBOX", &mail("Praxis <praxis@arzt.example>", &s.user, "Ihre Unterlagen", &format!("Guten Tag,\r\n\r\n{}anbei der Befund der {word} vom Montag.\r\n", "wie besprochen schicken wir Ihnen die Unterlagen. ".repeat(12)))).finish().unwrap();
    let _ = imap.logout();
    let dir = tempfile::tempdir().unwrap();
    let engine = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    engine.add_imap_account(settings(&s, &s.pass)).unwrap();
    engine.sync_all();
    // So tun, als wäre die Mail alt: nur der Kopf liegt auf dem Gerät, ihr Text nicht.
    {
        let db = rusqlite::Connection::open(dir.path().join("mail42.sqlite")).unwrap();
        db.execute("DELETE FROM bodies", []).unwrap();
        db.execute("DELETE FROM fts_done", []).unwrap();
        db.execute("DELETE FROM mail_fts", []).unwrap();
    }
    let mut st = engine.search_index_step(500).unwrap();
    while !st.done { st = engine.search_index_step(500).unwrap(); }
    assert!(engine.messages("everything".into(), Some(word.clone())).unwrap().is_empty());
    let loaded = engine.search_server(word.clone()).unwrap();
    assert!(loaded >= 1, "{loaded}");
    let hits = engine.messages("everything".into(), Some(word.to_lowercase())).unwrap();
    assert_eq!(hits.len(), 1);
    assert_eq!(hits[0].subject, "Ihre Unterlagen");
}
