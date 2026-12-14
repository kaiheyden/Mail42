//! Zeitmessung des Abgleichs gegen einen echten IMAP-Server (Kai, 14.12.2026: „Outlook ebenbürtig“).
//!
//! Läuft nur, wenn `MAIL42_TEST_IMAP=host:port:benutzer:passwort` gesetzt ist und der Posteingang dort schon
//! viele Mails hat (z. B. 6000). Zwischen Mail42 und Server sitzt ein kleiner Vermittler, der jede Sendung um
//! `MAIL42_PERF_LATENCY_MS` (Standard 40 ms je Richtung, wie Mobilfunk) verzögert.
//! `cargo test -p mail42-core --release --test perf_imap -- --ignored --nocapture`

use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::time::{Duration, Instant};

use mail42_core::{ImapAccountSettings, MailEngine, Security};

/// Vermittler mit Verzögerung: alles, was ankommt, geht `delay` später weiter (in beide Richtungen).
fn slow_proxy(target: String, delay: Duration) -> u16 {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    std::thread::spawn(move || {
        for client in listener.incoming().flatten() {
            let Ok(server) = TcpStream::connect(&target) else { continue };
            for (mut from, mut to) in [
                (client.try_clone().unwrap(), server.try_clone().unwrap()),
                (server, client),
            ] {
                std::thread::spawn(move || {
                    let (tx, rx) = std::sync::mpsc::channel::<(Instant, Vec<u8>)>();
                    let writer = std::thread::spawn(move || {
                        for (at, data) in rx {
                            let wait = (at + delay).saturating_duration_since(Instant::now());
                            std::thread::sleep(wait);
                            if to.write_all(&data).is_err() {
                                break;
                            }
                        }
                        let _ = to.shutdown(std::net::Shutdown::Write);
                    });
                    let mut buf = vec![0u8; 64 * 1024];
                    while let Ok(n) = from.read(&mut buf) {
                        if n == 0 || tx.send((Instant::now(), buf[..n].to_vec())).is_err() {
                            break;
                        }
                    }
                    drop(tx);
                    let _ = writer.join();
                });
            }
        }
    });
    port
}

fn line(name: &str, d: Duration) {
    println!("PERF | {name:<58} | {:>9.0} ms", d.as_secs_f64() * 1000.0);
}

#[test]
#[ignore = "Zeitmessung, braucht einen gefüllten IMAP-Testserver"]
fn measure_sync_and_open_against_a_server() {
    let Ok(v) = std::env::var("MAIL42_TEST_IMAP") else {
        eprintln!("MAIL42_TEST_IMAP fehlt");
        return;
    };
    let p: Vec<&str> = v.splitn(4, ':').collect();
    let delay_ms: u64 = std::env::var("MAIL42_PERF_LATENCY_MS").ok().and_then(|v| v.parse().ok()).unwrap_or(40);
    let port = slow_proxy(format!("{}:{}", p[0], p[1]), Duration::from_millis(delay_ms));
    println!("PERF | Verzögerung je Richtung: {delay_ms} ms (Hin und zurück {} ms)", delay_ms * 2);

    let dir = tempfile::tempdir().unwrap();
    let e = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    let settings = ImapAccountSettings {
        name: "Perf".into(),
        email: p[2].into(),
        imap_host: "127.0.0.1".into(),
        imap_port: port,
        imap_security: Security::None,
        username: p[2].into(),
        password: p[3].into(),
        smtp_host: "127.0.0.1".into(),
        smtp_port: 25,
        smtp_security: Security::None,
    };
    let t = Instant::now();
    let account = e.add_imap_account(settings).unwrap();
    line("Konto anlegen (Verbindungstest)", t.elapsed());

    let t = Instant::now();
    let r = e.sync_inbox();
    line(&format!("Erster Abgleich Posteingang ({} neue Mails)", r.new_messages), t.elapsed());
    assert!(r.errors.is_empty(), "{:?}", r.errors);

    let t = Instant::now();
    let r = e.sync_all();
    line(&format!("Danach Abgleich aller Ordner ({} neue)", r.new_messages), t.elapsed());

    let t = Instant::now();
    e.sync_inbox();
    line("Abgleich Posteingang, nichts Neues", t.elapsed());
    let t = Instant::now();
    e.sync_all();
    line("Abgleich alles, nichts Neues", t.elapsed());

    // Eine neue Mail kommt an: wie lange, bis sie in der Liste steht (ohne die Wartezeit von IDLE)?
    {
        let mut s = imap::ClientBuilder::new(p[0], p[1].parse().unwrap())
            .mode(imap::ConnectionMode::Plaintext)
            .connect()
            .unwrap()
            .login(p[2], p[3])
            .map_err(|(e, _)| e)
            .unwrap();
        let mail = format!(
            "From: Neu <neu@firma.example>\r\nTo: {}\r\nSubject: Ganz neu\r\nDate: {}\r\n\r\nHallo\r\n",
            p[2],
            chrono::Utc::now().to_rfc2822()
        );
        s.append("INBOX", mail.as_bytes()).finish().unwrap();
        let _ = s.logout();
    }
    let t = Instant::now();
    let r = e.sync_inbox();
    line(&format!("Abgleich Posteingang mit 1 neuen Mail ({} neu)", r.new_messages), t.elapsed());

    // Mails öffnen: neueste (Inhalt liegt schon da) und alte (nur Kopf gespeichert, Inhalt vom Server).
    let rows = e.messages(format!("account:{account}"), None).unwrap();
    println!("PERF | Mails in der Liste: {}", rows.len());
    let newest = rows.iter().find(|r| !r.pinned).unwrap().id;
    let t = Instant::now();
    e.message(newest, false).unwrap();
    line("Mail öffnen: neue Mail (Inhalt schon da)", t.elapsed());
    let mut old: Vec<i64> = rows.iter().rev().take(5).map(|r| r.id).collect();
    let mut times = vec![];
    for id in old.drain(..) {
        let t = Instant::now();
        e.message(id, false).unwrap();
        times.push(t.elapsed());
    }
    times.sort();
    line("Mail öffnen: alte Mail (Inhalt vom Server, Median von 5)", times[2]);
    let t = Instant::now();
    e.message(rows.last().unwrap().id, false).unwrap();
    line("Dieselbe alte Mail noch einmal (jetzt gespeichert)", t.elapsed());

    // Inhalte der älteren Mails im Hintergrund nachladen, danach öffnet sich jede sofort.
    let t = Instant::now();
    let mut total = 0;
    let mut steps = 0;
    loop {
        let n = e.prefetch_bodies(200);
        if n == 0 {
            break;
        }
        total += n;
        steps += 1;
    }
    line(&format!("Vorladen aller älteren Inhalte ({total} Mails, {steps} Schritte)"), t.elapsed());
    let old_id = rows[rows.len() - 10].id;
    let t = Instant::now();
    let d = e.message(old_id, false).unwrap();
    line("Mail öffnen: alte Mail nach dem Vorladen", t.elapsed());
    assert!(!d.plain_text.is_empty() || !d.html_document.is_empty());
    let again = e.messages(format!("account:{account}"), None).unwrap();
    let empty: Vec<String> = again.iter().filter(|r| r.preview.is_empty()).map(|r| r.subject.clone()).take(5).collect();
    println!("PERF | Ohne Vorschau nach dem Vorladen: {} (z. B. {empty:?})", again.iter().filter(|r| r.preview.is_empty()).count());

    let t = Instant::now();
    let n = e.search_server("Baustelle".into()).unwrap();
    line(&format!("Suche auf dem Server „Baustelle“ ({n} nachgeladen)"), t.elapsed());
}
