//! Echter Mail-Kreislauf gegen einen Testserver (nächtliche Tests, siehe tests/README.md).
//!
//! Anders als `imap_live.rs` geht hier jede Mail wirklich vom Absender zum Empfänger: Ein kleiner
//! Postausgangsserver im Test nimmt die Mail per SMTP an und legt sie per IMAP in den Posteingang
//! des Empfängers auf dem Dovecot. Zwei Mail42 (Kai und Anna) schreiben sich so hin und her.
//!
//! Läuft nur mit `MAIL42_TEST_E2E=host:port` (Dovecot aus tests/server/start.sh, Benutzer
//! kai@, anna@, gross@test.example, Passwort „geheim“). Wird beim nächtlichen Lauf nach
//! core/tests/ kopiert.

use mail42_core::{DraftAttachment, ImapAccountSettings, MailEngine, Security};
use std::io::{BufRead, BufReader, Write};
use std::sync::{Mutex, MutexGuard};
use std::time::{Duration, Instant};

const PASS: &str = "geheim";

/// Die Tests teilen sich die Postfächer: nacheinander laufen lassen.
static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());
fn lock() -> MutexGuard<'static, ()> {
    ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner())
}

fn server() -> Option<(String, u16)> {
    let v = std::env::var("MAIL42_TEST_E2E").ok()?;
    let (h, p) = v.split_once(':')?;
    Some((h.to_string(), p.parse().ok()?))
}

fn session(host: &str, port: u16, user: &str) -> imap::Session<imap::Connection> {
    imap::ClientBuilder::new(host, port)
        .mode(imap::ConnectionMode::Plaintext)
        .connect()
        .unwrap()
        .login(user, PASS)
        .map_err(|(e, _)| e)
        .unwrap()
}

/// Ein eindeutiges Wort pro Lauf, damit alte Mails im Postfach nicht stören.
fn tag() -> String {
    format!(
        "{:x}",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
            % 0xffff_ffff
    )
}

/// Postausgangsserver, der wirklich zustellt: jede angenommene Mail landet per IMAP APPEND im
/// Posteingang jedes Empfängers (nur Adressen @test.example). Gibt den Port zurück.
fn delivering_smtp(host: String, port: u16) -> u16 {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let smtp_port = listener.local_addr().unwrap().port();
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let Ok(mut stream) = stream else { continue };
            let host = host.clone();
            std::thread::spawn(move || {
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                let _ = stream.write_all(b"220 e2e ESMTP\r\n");
                let mut rcpt: Vec<String> = vec![];
                let mut line = String::new();
                loop {
                    line.clear();
                    if reader.read_line(&mut line).unwrap_or(0) == 0 {
                        break;
                    }
                    let upper = line.to_uppercase();
                    let reply: &[u8] = if upper.starts_with("EHLO") {
                        b"250-e2e\r\n250-AUTH PLAIN LOGIN\r\n250-8BITMIME\r\n250 SMTPUTF8\r\n"
                    } else if upper.starts_with("AUTH") {
                        b"235 ok\r\n"
                    } else if upper.starts_with("RCPT TO") {
                        let addr = line
                            .split(['<', '>'])
                            .nth(1)
                            .unwrap_or("")
                            .trim()
                            .to_lowercase();
                        rcpt.push(addr);
                        b"250 ok\r\n"
                    } else if upper.starts_with("DATA") {
                        let _ = stream.write_all(b"354 go\r\n");
                        let mut data: Vec<u8> = vec![];
                        let mut raw = vec![];
                        loop {
                            raw.clear();
                            if reader.read_until(b'\n', &mut raw).unwrap_or(0) == 0 || raw == b".\r\n" {
                                break;
                            }
                            // Punkt-Verdopplung (RFC 5321, 4.5.2) zurücknehmen.
                            let l = if raw.starts_with(b"..") { &raw[1..] } else { &raw[..] };
                            data.extend_from_slice(l);
                        }
                        for to in std::mem::take(&mut rcpt) {
                            if !to.ends_with("@test.example") {
                                continue;
                            }
                            let mut imap = session(&host, port, &to);
                            imap.append("INBOX", &data).finish().unwrap();
                            let _ = imap.logout();
                        }
                        b"250 ok\r\n"
                    } else if upper.starts_with("QUIT") {
                        let _ = stream.write_all(b"221 bye\r\n");
                        break;
                    } else {
                        b"250 ok\r\n"
                    };
                    let _ = stream.write_all(reply);
                }
            });
        }
    });
    smtp_port
}

struct Person {
    engine: std::sync::Arc<MailEngine>,
    _dir: tempfile::TempDir,
    account: i64,
}

fn person(host: &str, port: u16, user: &str, name: &str, smtp: u16) -> Person {
    let dir = tempfile::tempdir().unwrap();
    let engine = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    let account = engine
        .add_imap_account(ImapAccountSettings {
            name: name.into(),
            email: user.into(),
            imap_host: host.into(),
            imap_port: port,
            imap_security: Security::None,
            username: user.into(),
            password: PASS.into(),
            smtp_host: "127.0.0.1".into(),
            smtp_port: smtp,
            smtp_security: Security::None,
        })
        .unwrap();
    let report = engine.sync_all();
    assert!(report.errors.is_empty(), "{:?}", report.errors);
    Person {
        engine,
        _dir: dir,
        account,
    }
}

impl Person {
    /// Holt neue Mails, bis eine mit diesem Betreff im Posteingang ist (höchstens 20 s).
    fn wait_for(&self, subject: &str) -> mail42_core::MessageRow {
        let start = Instant::now();
        loop {
            let report = self.engine.sync_all();
            assert!(report.errors.is_empty(), "{:?}", report.errors);
            if let Some(m) = self
                .engine
                .messages("all-inboxes".into(), None)
                .unwrap()
                .into_iter()
                .find(|m| m.subject == subject)
            {
                return m;
            }
            assert!(
                start.elapsed() < Duration::from_secs(20),
                "Mail „{subject}“ kam nicht an"
            );
            std::thread::sleep(Duration::from_millis(500));
        }
    }

    fn folder_key(&self, title: &str) -> String {
        self.engine
            .sidebar()
            .unwrap()
            .iter()
            .flat_map(|s| s.items.iter())
            .find(|i| i.title == title)
            .unwrap_or_else(|| {
                let all: Vec<String> = self
                    .engine
                    .sidebar()
                    .unwrap()
                    .iter()
                    .flat_map(|s| s.items.iter().map(|i| format!("{}={}", i.title, i.key)))
                    .collect();
                panic!("Ordner {title} fehlt: {all:?}")
            })
            .key
            .clone()
    }
}

fn count_on_server(imap: &mut imap::Session<imap::Connection>, folder: &str, needle: &str) -> usize {
    imap.select(folder).unwrap();
    imap.uid_search(format!("SUBJECT \"{needle}\"")).unwrap().len()
}

/// Senden mit Anhängen, Empfangen beim anderen, Antworten, Weiterleiten mit dem Original-Anhang.
#[test]
fn send_receive_reply_forward_with_attachments() {
    let Some((host, port)) = server() else {
        eprintln!("MAIL42_TEST_E2E nicht gesetzt – übersprungen");
        return;
    };
    let _one = lock();
    let smtp = delivering_smtp(host.clone(), port);
    let kai = person(&host, port, "kai@test.example", "Kai Test", smtp);
    let anna = person(&host, port, "anna@test.example", "Anna Test", smtp);
    let t = tag();

    // Anhänge: Text mit Umlaut im Namen und eine „binäre“ Datei mit allen Bytewerten.
    let files = tempfile::tempdir().unwrap();
    let text_path = files.path().join("Übersicht März.txt");
    std::fs::write(&text_path, "Zeile 1\r\n.Punkt am Anfang\r\nÄÖÜ ß €\r\n").unwrap();
    let bin: Vec<u8> = (0..20_000u32).map(|i| (i * 7 % 256) as u8).collect();
    let bin_path = files.path().join("plan.pdf");
    std::fs::write(&bin_path, &bin).unwrap();

    let subject = format!("Angebot {t}");
    let mut draft = kai.engine.new_draft(kai.account).unwrap();
    draft.to = "Anna Test <anna@test.example>".into();
    draft.subject = subject.clone();
    draft.body = format!("Hallo Anna,\n\nanbei das Angebot {t}.\n.\nGruß Kai");
    for (name, path) in [("Übersicht März.txt", &text_path), ("plan.pdf", &bin_path)] {
        draft.attachments.push(DraftAttachment {
            name: name.into(),
            path: path.to_string_lossy().into_owned(),
            original_index: -1,
            size_label: String::new(),
        });
    }
    let out = kai.engine.send(draft).unwrap();
    assert_eq!(out.warning, "", "{out:?}");

    // Anna bekommt die Mail mit beiden Anhängen, Byte für Byte gleich.
    let got = anna.wait_for(&subject);
    assert!(got.unread);
    assert!(got.has_attachments);
    assert_eq!(got.sender, "Kai Test");
    let detail = anna.engine.message(got.id, false).unwrap();
    assert!(detail.plain_text.contains(&format!("anbei das Angebot {t}.")), "{}", detail.plain_text);
    assert!(detail.plain_text.contains("Gruß Kai"), "{}", detail.plain_text);
    let names: Vec<_> = detail.attachments.iter().map(|a| a.name.clone()).collect();
    assert_eq!(names, vec!["Übersicht März.txt", "plan.pdf"], "{names:?}");
    let a0 = anna.engine.attachment(got.id, 0).unwrap();
    assert_eq!(a0.name, "Übersicht März.txt");
    assert_eq!(
        String::from_utf8_lossy(&a0.data).replace("\r\n", "\n"),
        "Zeile 1\n.Punkt am Anfang\nÄÖÜ ß €\n"
    );
    let a1 = anna.engine.attachment(got.id, 1).unwrap();
    assert_eq!(a1.data, bin, "Binärer Anhang kam verändert an");

    // Kai hat seine Kopie in „Gesendet“ (auf dem Server).
    let mut kai_imap = session(&host, port, "kai@test.example");
    assert_eq!(count_on_server(&mut kai_imap, "Sent", &subject), 1);

    // Anna antwortet. Kai bekommt „AW: …“ mit Verlauf; Annas Original gilt als beantwortet.
    let mut reply = anna.engine.reply_draft(got.id, false).unwrap();
    assert!(reply.to.contains("kai@test.example"), "{}", reply.to);
    assert_eq!(reply.subject, format!("AW: {subject}"));
    reply.body = format!("Danke Kai, passt {t}.");
    anna.engine.send(reply).unwrap();
    let answer = kai.wait_for(&format!("AW: {subject}"));
    let detail = kai.engine.message(answer.id, false).unwrap();
    assert!(detail.plain_text.contains(&format!("Danke Kai, passt {t}.")), "{}", detail.plain_text);
    assert!(detail.plain_text.contains(&format!("anbei das Angebot {t}.")), "Verlauf fehlt: {}", detail.plain_text);
    let original = anna
        .engine
        .messages("all-inboxes".into(), None)
        .unwrap()
        .into_iter()
        .find(|m| m.id == got.id)
        .unwrap();
    assert!(original.answered);

    // Kai antwortet auf die Antwort: kein „AW: AW:“.
    let again = kai.engine.reply_draft(answer.id, false).unwrap();
    assert_eq!(again.subject, format!("AW: {subject}"));

    // Anna leitet Kais Mail weiter, die Anhänge des Originals gehen mit.
    let mut fwd = anna.engine.forward_draft(got.id).unwrap();
    assert_eq!(fwd.subject, format!("WG: {subject}"));
    assert_eq!(fwd.attachments.len(), 2, "{:?}", fwd.attachments);
    fwd.to = "kai@test.example".into();
    fwd.body = "Zur Info.".into();
    anna.engine.send(fwd).unwrap();
    let forwarded = kai.wait_for(&format!("WG: {subject}"));
    assert!(forwarded.has_attachments);
    let pdf = kai.engine.attachment(forwarded.id, 1).unwrap();
    assert_eq!(pdf.data, bin, "Weitergeleiteter Anhang kam verändert an");
}

/// Formatierte Mail (HTML aus dem Editor) kommt formatiert und als reiner Text an.
#[test]
fn formatted_mail_arrives_with_html_and_text() {
    let Some((host, port)) = server() else { return };
    let _one = lock();
    let smtp = delivering_smtp(host.clone(), port);
    let kai = person(&host, port, "kai@test.example", "Kai Test", smtp);
    let anna = person(&host, port, "anna@test.example", "Anna Test", smtp);
    let t = tag();
    let subject = format!("Formatiert {t}");
    let mut draft = kai.engine.new_draft(kai.account).unwrap();
    draft.to = "anna@test.example".into();
    draft.subject = subject.clone();
    draft.body = "Das ist wichtig.".into();
    draft.body_html = "<p>Das ist <b>wichtig</b>.</p>".into();
    kai.engine.send(draft).unwrap();
    let got = anna.wait_for(&subject);
    let detail = anna.engine.message(got.id, false).unwrap();
    assert!(detail.plain_text.contains("Das ist"), "{}", detail.plain_text);
    assert!(
        detail.html_document.contains("<b>wichtig</b>") || detail.html_document.contains("<strong>wichtig</strong>"),
        "Fett fehlt in der Anzeige"
    );
}

/// Entwurf: speichern liegt auf dem Server, ein zweites Mail42 (anderes Gerät) sieht ihn,
/// schreibt weiter und sendet; danach ist er aus „Entwürfe“ verschwunden.
#[test]
fn draft_on_one_device_sent_from_another() {
    let Some((host, port)) = server() else { return };
    let _one = lock();
    let smtp = delivering_smtp(host.clone(), port);
    let laptop = person(&host, port, "kai@test.example", "Kai Test", smtp);
    let anna = person(&host, port, "anna@test.example", "Anna Test", smtp);
    let t = tag();
    let subject = format!("Entwurf {t}");
    let mut note = laptop.engine.new_draft(laptop.account).unwrap();
    note.to = "anna@test.example".into();
    note.subject = subject.clone();
    note.body = "Erster Teil.".into();
    let saved = laptop.engine.save_draft(note).unwrap();
    assert!(saved.draft_id != 0);
    let mut imap = session(&host, port, "kai@test.example");
    assert_eq!(count_on_server(&mut imap, "Drafts", &subject), 1);

    let phone = person(&host, port, "kai@test.example", "Kai Test", smtp);
    let drafts = phone.folder_key("Entwürfe");
    let row = phone
        .engine
        .messages(drafts, None)
        .unwrap()
        .into_iter()
        .find(|m| m.subject == subject)
        .expect("Entwurf ist auf dem zweiten Gerät nicht zu sehen");
    let mut draft = phone.engine.edit_draft(row.id).unwrap();
    assert_eq!(draft.body, "Erster Teil.");
    draft.body = "Erster Teil. Zweiter Teil.".into();
    phone.engine.send(draft).unwrap();
    assert_eq!(count_on_server(&mut imap, "Drafts", &subject), 0, "Entwurf blieb nach dem Senden liegen");
    let got = anna.wait_for(&subject);
    let detail = anna.engine.message(got.id, false).unwrap();
    assert!(detail.plain_text.contains("Zweiter Teil."), "{}", detail.plain_text);
}

/// Verschieben in einen neuen Unterordner, Markieren und Löschen kommen auf dem Server an und
/// sind auf einem zweiten Gerät nach dem Abgleich genauso zu sehen.
#[test]
fn move_flag_delete_reach_the_server_and_the_other_device() {
    let Some((host, port)) = server() else { return };
    let _one = lock();
    let smtp = delivering_smtp(host.clone(), port);
    let kai = person(&host, port, "kai@test.example", "Kai Test", smtp);
    let anna = person(&host, port, "anna@test.example", "Anna Test", smtp);
    let t = tag();
    for n in 1..=3 {
        let mut d = anna.engine.new_draft(anna.account).unwrap();
        d.to = "kai@test.example".into();
        d.subject = format!("Ablage {t} {n}");
        d.body = format!("Nummer {n}");
        anna.engine.send(d).unwrap();
    }
    let m1 = kai.wait_for(&format!("Ablage {t} 1"));
    let m2 = kai.wait_for(&format!("Ablage {t} 2"));
    let m3 = kai.wait_for(&format!("Ablage {t} 3"));

    let parent = kai
        .engine
        .create_folder(kai.account, format!("Kunden {t}"), String::new())
        .unwrap();
    let child = kai
        .engine
        .create_folder(kai.account, "Müller & Söhne".into(), parent)
        .unwrap();
    kai.engine.move_messages(vec![m1.id], child.clone()).unwrap();
    kai.engine.set_flagged(m2.id, true).unwrap();
    kai.engine.set_read(m2.id, true).unwrap();
    kai.engine.delete_messages(vec![m3.id]).unwrap();
    let report = kai.engine.flush_changes();
    assert!(report.errors.is_empty(), "{:?}", report.errors);

    let mut imap = session(&host, port, "kai@test.example");
    assert_eq!(count_on_server(&mut imap, "INBOX", &format!("Ablage {t} 1")), 0);
    assert_eq!(count_on_server(&mut imap, "INBOX", &format!("Ablage {t} 3")), 0);
    assert_eq!(count_on_server(&mut imap, "Gel&APY-schte Elemente", &format!("Ablage {t} 3")), 1);
    imap.select("INBOX").unwrap();
    let uids = imap.uid_search(format!("SUBJECT \"Ablage {t} 2\" FLAGGED SEEN")).unwrap();
    assert_eq!(uids.len(), 1, "Markierung/gelesen kam nicht auf dem Server an");
    let folders = imap.list(None, Some("*")).unwrap();
    let names: Vec<String> = folders.iter().map(|f| f.name().to_string()).collect();
    let sub = names
        .iter()
        .find(|n| n.starts_with(&format!("Kunden {t}")) && n.len() > format!("Kunden {t}").len())
        .unwrap_or_else(|| panic!("Unterordner fehlt: {names:?}"))
        .clone();
    imap.select(&sub).unwrap();
    assert_eq!(imap.uid_search(format!("SUBJECT \"Ablage {t} 1\"")).unwrap().len(), 1);

    // Zweites Gerät sieht dasselbe.
    let phone = person(&host, port, "kai@test.example", "Kai Test", smtp);
    let inbox = phone.engine.messages("all-inboxes".into(), None).unwrap();
    assert!(!inbox.iter().any(|m| m.subject == format!("Ablage {t} 1")));
    assert!(!inbox.iter().any(|m| m.subject == format!("Ablage {t} 3")));
    let two = inbox.iter().find(|m| m.subject == format!("Ablage {t} 2")).unwrap();
    assert!(two.flagged && !two.unread);
    let moved = phone.engine.messages(phone.folder_key(&format!("Kunden {t} / Müller & Söhne")), None).unwrap();
    assert!(moved.iter().any(|m| m.subject == format!("Ablage {t} 1")));
}

/// Kai, 16.12.2026: großes Postfach mit verstreuten UIDs. Der Server erlaubt (wie Strato) nur
/// kurze Befehlszeilen; früher scheiterte der Abgleich mit „Command line too long“ und der
/// Posteingang kam nie mehr durch. Prüft Abgleich, erneuten Abgleich, Flag-Änderungen von außen
/// und Löschen vieler verstreuter Mails auf einmal.
#[test]
fn big_mailbox_with_scattered_uids() {
    let Some((host, port)) = server() else { return };
    let _one = lock();
    let user = "gross@test.example";
    let mut imap = session(&host, port, user);
    imap.select("INBOX").unwrap();
    let total: usize = std::env::var("MAIL42_TEST_BIG")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(12_000);
    // Nur beim ersten Lauf füllen (der Server bleibt zwischen den Tests stehen).
    let have = imap.uid_search("ALL").unwrap().len();
    if have < total / 2 {
        let started = Instant::now();
        for n in 0..total {
            let mail = format!(
                "From: Absender {n} <a{n}@x.example>\r\nTo: {user}\r\nSubject: Masse {n}\r\n\
Date: Mon, 30 Nov 2026 10:00:00 +0100\r\nMessage-ID: <masse-{n}@x.example>\r\n\r\nInhalt {n}\r\n"
            );
            imap.append("INBOX", mail.as_bytes())
                .flag(imap::types::Flag::Seen)
                .finish()
                .unwrap();
        }
        // Jede zweite löschen: verstreute UIDs, die sich nicht zu Bereichen zusammenfassen lassen.
        let odd: Vec<String> = (1..=total as u32).step_by(2).map(|u| u.to_string()).collect();
        for chunk in odd.chunks(1000) {
            imap.uid_store(chunk.join(","), "+FLAGS.SILENT (\\Deleted)").unwrap();
        }
        imap.expunge().unwrap();
        eprintln!("{total} Mails angelegt in {:?}", started.elapsed());
    }
    let left = imap.uid_search("ALL").unwrap().len();
    assert!(left >= total / 2 - 10, "nur {left} Mails im Postfach");

    let dir = tempfile::tempdir().unwrap();
    let engine = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    let started = Instant::now();
    engine
        .add_imap_account(ImapAccountSettings {
            name: "Groß".into(),
            email: user.into(),
            imap_host: host.clone(),
            imap_port: port,
            imap_security: Security::None,
            username: user.into(),
            password: PASS.into(),
            smtp_host: "127.0.0.1".into(),
            smtp_port: 25,
            smtp_security: Security::None,
        })
        .unwrap();
    let first = engine.sync_all();
    assert!(first.errors.is_empty() && first.offline.is_empty(), "Erster Abgleich: {:?} {:?}", first.errors, first.offline);
    eprintln!("Erster Abgleich: {:?}", started.elapsed());
    let rows = engine.messages("all-inboxes".into(), None).unwrap();
    assert!(rows.len() >= 1000, "nur {} Mails in der Liste", rows.len());

    // Von außen (anderes Programm) ein paar Mails markieren/ungelesen machen.
    let uids: Vec<u32> = imap.uid_search("ALL").unwrap().into_iter().collect();
    let mut sorted = uids.clone();
    sorted.sort_unstable();
    let newest = *sorted.last().unwrap();
    imap.uid_store(newest.to_string(), "+FLAGS (\\Flagged)").unwrap();
    imap.uid_store(newest.to_string(), "-FLAGS (\\Seen)").unwrap();

    for round in 1..=2 {
        let started = Instant::now();
        let again = engine.sync_all();
        assert!(
            again.errors.is_empty() && again.offline.is_empty(),
            "Abgleich {round}: {:?} {:?}",
            again.errors,
            again.offline
        );
        eprintln!("Abgleich {round}: {:?}", started.elapsed());
    }
    let rows = engine.messages("all-inboxes".into(), None).unwrap();
    let top = rows
        .iter()
        .find(|m| m.flagged)
        .expect("Markierung von außen kam nicht an");
    assert!(top.unread, "Ungelesen von außen kam nicht an");

    // Viele verstreute Mails auf einmal löschen (z. B. KI-Aufräumen, „Alle markieren“).
    let victims: Vec<i64> = rows.iter().step_by(2).take(1500).map(|m| m.id).collect();
    let count = victims.len();
    engine.delete_messages(victims).unwrap();
    let pushed = engine.flush_changes();
    assert!(pushed.errors.is_empty() && pushed.offline.is_empty(), "Löschen: {:?} {:?}", pushed.errors, pushed.offline);
    imap.select("INBOX").unwrap();
    let after = imap.uid_search("ALL").unwrap().len();
    assert_eq!(after, left - count, "Auf dem Server wurde nicht alles gelöscht");
    let last = engine.sync_all();
    assert!(last.errors.is_empty() && last.offline.is_empty(), "{:?} {:?}", last.errors, last.offline);
}
