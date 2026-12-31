//! Zeitmessung mit realistischen Datenmengen (Kai, 14.12.2026: „Outlook oder Thunderbird ebenbürtig“).
//!
//! Baut einen Speicher wie nach einem echten Abgleich (mehrere Konten, je Posteingang 5000 Mails, Gesendet,
//! Archivordner; die neuesten mit Inhalt, ältere nur mit Kopf, wie `imap_sync` es hält) und misst, was die
//! Apps im Alltag aufrufen: Start, Liste, Ordnerwechsel, Mail öffnen, Suche, Suchindex, Speichern beim Abgleich
//! und wie lange die Liste wartet, während im Hintergrund abgeglichen wird.
//!
//! Läuft nur auf Wunsch (dauert etwa eine Minute):
//! `cargo test -p mail42-core --release --lib perf -- --ignored --nocapture`
//! `MAIL42_PERF_ACCOUNTS=5` ändert die Anzahl der Konten (Standard 3).

use std::sync::Arc;
use std::time::{Duration, Instant};

use crate::engine::MailEngine;
use crate::model::{AccountKind, FolderRole, Security};
use crate::store::NewMessage;

/// Misst `f` `runs`-mal und liefert (Median, langsamster Lauf).
fn time<T>(runs: usize, mut f: impl FnMut() -> T) -> (Duration, Duration) {
    let mut all: Vec<Duration> = (0..runs)
        .map(|_| {
            let t = Instant::now();
            std::hint::black_box(f());
            t.elapsed()
        })
        .collect();
    all.sort();
    (all[all.len() / 2], *all.last().unwrap())
}

fn ms(d: Duration) -> String {
    format!("{:.1} ms", d.as_secs_f64() * 1000.0)
}

fn report(name: &str, (median, worst): (Duration, Duration)) {
    println!("PERF | {name:<58} | {:>10} | max {:>10}", ms(median), ms(worst));
}

const WORDS: &[&str] = &[
    "Angebot", "Rechnung", "Termin", "Alarmanlage", "Wartung", "Kamera", "Montag", "Bestellung", "Lieferung",
    "Rückfrage", "Projekt", "Baustelle", "Begehung", "Freigabe", "Zahlung", "Vertrag", "Störung", "Brandmelder",
    "Unterlagen", "Kunde", "Planung", "Besprechung", "Auftrag", "Mahnung", "Prüfung", "Netzwerk", "Zugang",
];

fn words(seed: usize, n: usize) -> String {
    (0..n).map(|i| WORDS[(seed * 7 + i * 13) % WORDS.len()]).collect::<Vec<_>>().join(" ")
}

/// Eine Mail, wie sie im Alltag ankommt: Werbung mit viel HTML, normale Mails mit Verlauf, ab und zu ein PDF.
fn mail(i: usize, to: &str, days_ago: f64) -> Vec<u8> {
    let date = chrono::Local::now() - chrono::Duration::seconds((days_ago * 86400.0) as i64);
    let kind = i % 10;
    let (from, subject) = match kind {
        0..=4 => (format!("Shop {} <news{}@shop{}.example>", i % 40, i % 40, i % 40), format!("Angebote der Woche: {}", words(i, 4))),
        5..=7 => (format!("Kunde {} <kunde{}@firma{}.example>", i % 300, i % 300, i % 300), format!("AW: {}", words(i, 3))),
        8 => (format!("Lieferant {} <buchhaltung@lieferant{}.example>", i % 20, i % 20), format!("Rechnung {} {}", 100000 + i, words(i, 2))),
        _ => (format!("Kollege {} <k{}@klug.example>", i % 12, i % 12), format!("{} bei {}", words(i, 2), words(i + 1, 1))),
    };
    let mut head = format!(
        "From: {from}\r\nTo: {to}\r\nSubject: {subject}\r\nDate: {}\r\nMessage-ID: <perf{i}@test>\r\nMIME-Version: 1.0\r\n",
        date.to_rfc2822()
    );
    if kind <= 4 {
        head.push_str("List-Unsubscribe: <https://shop.example/abmelden>\r\nList-Unsubscribe-Post: List-Unsubscribe=One-Click\r\n");
        // Werbung: großes HTML mit Tabellen, Stilen und Bildern aus dem Netz (~30 KB).
        let mut html = String::from("<html><head><style>body{font-family:Arial} .x{color:#333;padding:8px} td{border:0}</style></head><body><table width=600>");
        for row in 0..60 {
            html.push_str(&format!(
                "<tr><td class=x><img src=\"https://cdn.shop.example/p/{row}.jpg\" width=120><b>{}</b><p>{} – jetzt nur {},99 €. {}</p><a href=\"https://shop.example/a/{row}?utm=perf\">Ansehen</a></td></tr>",
                words(i + row, 3), words(i * row + 1, 12), 10 + row, words(row, 20)
            ));
        }
        html.push_str("</table></body></html>");
        head.push_str("Content-Type: text/html; charset=utf-8\r\n\r\n");
        head.push_str(&html);
    } else if kind == 8 {
        // Rechnung mit PDF (~150 KB Anhang).
        let pdf = "JVBERi0xLjQKJcfsj6IKNSAwIG9iago8PC9MZW5ndGggNiAwIFI+PgpzdHJlYW0K".repeat(2400);
        let lines: Vec<&str> = (0..pdf.len()).step_by(76).map(|s| &pdf[s..(s + 76).min(pdf.len())]).collect();
        head.push_str(&format!(
            "Content-Type: multipart/mixed; boundary=\"b{i}\"\r\n\r\n--b{i}\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nSehr geehrte Damen und Herren,\r\nanbei die Rechnung. {}\r\n\r\n--b{i}\r\nContent-Type: application/pdf; name=\"Rechnung-{i}.pdf\"\r\nContent-Disposition: attachment; filename=\"Rechnung-{i}.pdf\"\r\nContent-Transfer-Encoding: base64\r\n\r\n{}\r\n--b{i}--\r\n",
            words(i, 30),
            lines.join("\r\n")
        ));
    } else {
        // Normale Mail mit Text, HTML und zitiertem Verlauf (~8 KB).
        let mut text = format!("Hallo,\r\n\r\n{}\r\n\r\nViele Grüße\r\nKai\r\n", words(i, 60));
        for q in 0..6 {
            text.push_str(&format!("\r\nAm 0{}.12.2026 schrieb Kunde:\r\n> {}\r\n", q + 1, words(i + q, 50)));
        }
        let html = format!("<div>{}</div>", text.replace("\r\n", "<br>"));
        head.push_str(&format!(
            "Content-Type: multipart/alternative; boundary=\"a{i}\"\r\n\r\n--a{i}\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n{text}\r\n--a{i}\r\nContent-Type: text/html; charset=utf-8\r\n\r\n{html}\r\n--a{i}--\r\n"
        ));
    }
    head.into_bytes()
}

/// Nur der Kopf (so speichert der Abgleich ältere Mails).
fn header_only(raw: &[u8]) -> &[u8] {
    let end = raw.windows(4).position(|w| w == b"\r\n\r\n").map(|p| p + 4).unwrap_or(raw.len());
    &raw[..end]
}

struct Built {
    inbox_ids: Vec<i64>,
    folder_keys: Vec<String>,
    newsletter_id: i64,
    plain_id: i64,
    invoice_id: i64,
    total: usize,
    bodies: usize,
}

/// Füllt den Speicher wie ein echter Abgleich: Posteingang und Gesendet je 5000, drei Archivordner je 3000,
/// Inhalt für die neuesten 500 (Eingang/Gesendet) bzw. 200 (andere), dazu bereits geöffnete ältere Mails.
fn fill(e: &MailEngine, accounts: usize) -> Built {
    let s = e.store();
    let mut b = Built { inbox_ids: vec![], folder_keys: vec![], newsletter_id: 0, plain_id: 0, invoice_id: 0, total: 0, bodies: 0 };
    let mut n = 0usize;
    for a in 0..accounts {
        let email = format!("kai{a}@klug.example");
        let account = s
            .insert_account(AccountKind::Imap, &format!("Konto {a}"), &email, "#08f", "imap.example", 993, Security::Tls, "kai", "smtp.example", 465, Security::Tls)
            .unwrap();
        let folders = [
            ("INBOX", "Posteingang", FolderRole::Inbox, 5000usize, 500usize),
            ("Sent", "Gesendet", FolderRole::Sent, 5000, 500),
            ("Archiv/2025", "2025", FolderRole::Other, 3000, 200),
            ("Archiv/Kunden", "Kunden", FolderRole::Other, 3000, 200),
            ("Archiv/Lieferanten", "Lieferanten", FolderRole::Other, 3000, 200),
            ("Trash", "Papierkorb", FolderRole::Trash, 300, 50),
        ];
        for (path, name, role, keep, full) in folders {
            let folder = s.upsert_folder(account, path, name, role, path.matches('/').count() as u32, "/").unwrap();
            b.folder_keys.push(format!("folder:{folder}"));
            let tx = s.conn.unchecked_transaction().unwrap();
            for k in 0..keep {
                n += 1;
                let raw = mail(n, &email, k as f64 * 0.15);
                // Neueste mit Inhalt; dazu jede 12. ältere (schon einmal geöffnet, Inhalt nachgeladen).
                let with_body = k < full || k % 12 == 0;
                let stored: &[u8] = if with_body { &raw } else { header_only(&raw) };
                let parsed = crate::mime::summarize(stored, 0);
                let id = s
                    .insert_message(account, folder, &NewMessage {
                        uid: (keep - k) as u32,
                        parsed: &parsed,
                        seen: k > 40 && k % 9 != 0,
                        flagged: k % 97 == 0,
                        answered: k % 5 == 0,
                        keywords: &[],
                        raw: with_body.then_some(stored),
                    })
                    .unwrap();
                b.total += 1;
                b.bodies += with_body as usize;
                if role == FolderRole::Inbox {
                    b.inbox_ids.push(id);
                    if a == 0 && k < 50 {
                        match n % 10 {
                            0..=4 if b.newsletter_id == 0 => b.newsletter_id = id,
                            5..=7 if b.plain_id == 0 => b.plain_id = id,
                            8 if b.invoice_id == 0 => b.invoice_id = id,
                            _ => {}
                        }
                    }
                }
            }
            tx.commit().unwrap();
        }
    }
    b
}

#[test]
#[ignore = "Zeitmessung, läuft nur auf Wunsch"]
fn measure_everyday_operations() {
    let accounts: usize = std::env::var("MAIL42_PERF_ACCOUNTS").ok().and_then(|v| v.parse().ok()).unwrap_or(3);
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().to_string_lossy().into_owned();

    // ---------- Daten wie nach dem Abgleich ----------
    let t = Instant::now();
    let built = {
        let e = MailEngine::open(path.clone()).unwrap();
        fill(&e, accounts)
    };
    let fill_time = t.elapsed();
    let db = std::fs::metadata(dir.path().join("mail42.sqlite")).map(|m| m.len()).unwrap_or(0);
    println!(
        "PERF | Daten: {} Konten, {} Mails, {} mit Inhalt, Datenbank {} MB, Aufbau {:.1} s",
        accounts,
        built.total,
        built.bodies,
        db / 1_000_000,
        fill_time.as_secs_f64()
    );

    // ---------- Start: Speicher öffnen, Startseite, Seitenleiste, erste Liste ----------
    report("Start: Speicher öffnen (MailEngine::open)", time(5, || MailEngine::open(path.clone()).unwrap()));
    let e: Arc<MailEngine> = MailEngine::open(path.clone()).unwrap();
    report("Start: Startseite (home)", time(5, || e.home(false).unwrap()));
    report("Start: Seitenleiste (sidebar)", time(5, || e.sidebar().unwrap()));
    report("Start: Seitenleiste Favoriten (sidebar_favorites)", time(5, || e.sidebar_favorites().unwrap()));
    report("Start: Widget (widget_summary)", time(5, || e.widget_summary()));
    let t = Instant::now();
    let rows = e.messages("all-inboxes".into(), None).unwrap();
    let first_list = t.elapsed();
    report(&format!("Liste: Alle Eingänge ({} Zeilen)", rows.len()), time(5, || e.messages("all-inboxes".into(), None).unwrap()));
    report("Liste: Alle Eingänge, erste 200 (messages_first)", time(5, || e.messages_first("all-inboxes".into(), None, 200).unwrap()));
    report("Suche erste 200: „xyzunbekannt“ Überall", time(5, || e.messages_first("everything".into(), Some("xyzunbekannt".into()), 200).unwrap()));
    report("Suche erste 200: „Kunde 17“ Überall", time(5, || e.messages_first("everything".into(), Some("Kunde 17".into()), 200).unwrap()));
    println!("PERF | {:<58} | {:>10}", "  (allererster Aufruf davon)", ms(first_list));

    // Wie viel die App über die Brücke bekommt: grob die Textmenge der Zeilen.
    let bytes: usize = rows.iter().map(|r| r.subject.len() + r.preview.len() + r.sender.len() + r.section.len() + 200).sum();
    println!("PERF | {:<58} | {:>7} KB", "  Datenmenge der Liste über die Brücke (geschätzt)", bytes / 1000);

    // ---------- Ordnerwechsel ----------
    let account_key = rows.first().map(|r| format!("account:{}", r.account_id)).unwrap();
    report("Ordnerwechsel: ein Konto-Eingang", time(5, || e.messages(account_key.clone(), None).unwrap()));
    report("Ordnerwechsel: Gesendet (Ordner)", time(5, || e.messages(built.folder_keys[1].clone(), None).unwrap()));
    report("Ordnerwechsel: Archivordner 3000 Mails", time(5, || e.messages(built.folder_keys[2].clone(), None).unwrap()));
    report("Ordnerwechsel: Alle Gesendeten", time(5, || e.messages("all-sent".into(), None).unwrap()));
    report("Ordnerwechsel: Ungelesen", time(5, || e.messages("unread".into(), None).unwrap()));
    report("Ordnerwechsel: Markiert", time(5, || e.messages("flagged".into(), None).unwrap()));
    report("Ordnerwechsel: Braucht Antwort (smart:reply)", time(3, || e.messages("smart:reply".into(), None).unwrap()));
    report("Ordnerwechsel: Wichtig (smart:important)", time(3, || e.messages("smart:important".into(), None).unwrap()));
    report("Ordnerwechsel: Rechnungen (smart:invoices)", time(3, || e.messages("smart:invoices".into(), None).unwrap()));

    // ---------- Mail öffnen ----------
    report("Mail öffnen: Werbung mit großem HTML", time(9, || e.message(built.newsletter_id, false).unwrap()));
    report("Mail öffnen: normale Mail mit Verlauf", time(9, || e.message(built.plain_id, false).unwrap()));
    report("Mail öffnen: Rechnung mit PDF", time(9, || e.message(built.invoice_id, false).unwrap()));
    report("Mail öffnen: Werbung dunkel", time(9, || e.message(built.newsletter_id, true).unwrap()));
    let top: Vec<i64> = rows.iter().take(20).map(|r| r.id).collect();
    report("Vorladen: die obersten 20 Mails nacheinander öffnen", time(3, || {
        for id in &top {
            let _ = e.message(*id, false);
        }
    }));
    report("Als gelesen markieren (set_read)", time(9, || e.set_read(built.plain_id, true).unwrap()));

    // ---------- Suche ----------
    report("Suche ohne Index: „Alarmanlage“ in Alle Eingänge", time(5, || e.messages("all-inboxes".into(), Some("Alarmanlage".into())).unwrap()));
    report("Suche ohne Index: „xyzunbekannt“ (kein Treffer)", time(5, || e.messages("all-inboxes".into(), Some("xyzunbekannt".into())).unwrap()));
    let t = Instant::now();
    let mut steps = 0;
    let mut worst_step = Duration::ZERO;
    loop {
        let ts = Instant::now();
        let st = e.search_index_step(500).unwrap();
        worst_step = worst_step.max(ts.elapsed());
        steps += 1;
        if st.done {
            break;
        }
    }
    println!(
        "PERF | {:<58} | {:>10} | {} Schritte, längster {}",
        "Suchindex komplett aufbauen (500er Schritte)",
        ms(t.elapsed()),
        steps,
        ms(worst_step)
    );
    report("Suche mit Index: „Alarmanlage“ in Alle Eingänge", time(5, || e.messages("all-inboxes".into(), Some("Alarmanlage".into())).unwrap()));
    report("Suche mit Index: „Alarmanlage“ Überall", time(5, || e.messages("everything".into(), Some("Alarmanlage".into())).unwrap()));
    report("Suche mit Index: „xyzunbekannt“ Überall", time(5, || e.messages("everything".into(), Some("xyzunbekannt".into())).unwrap()));
    report("Suche: „von:kunde1 seit:7“", time(5, || e.messages("everything".into(), Some("von:kunde1 seit:7".into())).unwrap()));
    report("Suche: Tippen „A“ (1 Buchstabe) Überall", time(5, || e.messages("everything".into(), Some("A".into())).unwrap()));
    report("Adressvorschläge beim Schreiben („kun“)", time(5, || e.suggest_contacts("kun".into())));
    report("Anhänge-Übersicht", time(3, || e.attachment_overview(None).unwrap()));

    // ---------- Abgleich: Zerlegen und Speichern neuer Mails ----------
    let raws: Vec<Vec<u8>> = (0..500).map(|i| mail(1_000_000 + i, "kai0@klug.example", 0.0)).collect();
    report("Abgleich: 500 neue Mails zerlegen (mime::summarize)", time(3, || {
        raws.iter().map(|r| crate::mime::summarize(r, 0)).collect::<Vec<_>>()
    }));
    {
        let parsed: Vec<_> = raws.iter().map(|r| crate::mime::summarize(r, 0)).collect();
        let folder: i64 = built.folder_keys[2].trim_start_matches("folder:").parse().unwrap();
        let mut uid = 900_000u32;
        report("Abgleich: 500 neue Mails speichern (eine Transaktion)", time(3, || {
            let s = e.store();
            let tx = s.conn.unchecked_transaction().unwrap();
            for (p, r) in parsed.iter().zip(&raws) {
                uid += 1;
                s.insert_message(1, folder, &NewMessage { uid, parsed: p, seen: false, flagged: false, answered: false, keywords: &[], raw: Some(r) }).unwrap();
            }
            tx.commit().unwrap();
        }));
        report("Abgleich: bekannte UIDs eines Ordners (known_uids)", time(5, || e.store().known_uids(folder).unwrap()));
    }

    // ---------- Liste, während im Hintergrund gearbeitet wird ----------
    // Der Abgleich und der Suchindex halten dieselbe Datenbanksperre wie die Liste.
    {
        let bg = e.clone();
        let stop = Arc::new(std::sync::atomic::AtomicBool::new(false));
        let stop2 = stop.clone();
        let raws2 = raws.clone();
        let worker = std::thread::spawn(move || {
            let mut uid = 950_000u32;
            let folder: i64 = 3;
            while !stop2.load(std::sync::atomic::Ordering::Relaxed) {
                // wie save_new: 40 Mails zerlegen, dann in einem Rutsch unter der Sperre speichern
                let parsed: Vec<_> = raws2.iter().take(40).map(|r| crate::mime::summarize(r, 0)).collect();
                let s = bg.store();
                let tx = s.conn.unchecked_transaction().unwrap();
                for (p, r) in parsed.iter().zip(&raws2) {
                    uid += 1;
                    s.insert_message(1, folder, &NewMessage { uid, parsed: p, seen: false, flagged: false, answered: false, keywords: &[], raw: Some(r) }).unwrap();
                }
                tx.commit().unwrap();
                drop(s);
                // danach Suchindex für die neuen; wie im echten Abgleich kommt zwischendurch das Netz
                let _ = bg.search_index_step(150);
                std::thread::sleep(Duration::from_millis(30));
            }
        });
        std::thread::sleep(Duration::from_millis(200));
        report("Liste Alle Eingänge WÄHREND Abgleich+Index läuft", time(9, || e.messages("all-inboxes".into(), None).unwrap()));
        report("Mail öffnen WÄHREND Abgleich+Index läuft", time(9, || e.message(built.plain_id, false).unwrap()));
        stop.store(true, std::sync::atomic::Ordering::Relaxed);
        worker.join().unwrap();
    }
    let _ = built.inbox_ids.len();
}

/// Wo die Zeit in Liste, Seitenleiste und Startseite hängen bleibt (einzelne Bausteine).
#[test]
#[ignore = "Zeitmessung, läuft nur auf Wunsch"]
fn measure_building_blocks() {
    use crate::store::MessageFilter;
    let dir = tempfile::tempdir().unwrap();
    let e = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    fill(&e, 3);
    let s = e.store();
    report("store.list(AllInboxes, 5000) roh", time(5, || s.list(&MessageFilter::AllInboxes, None, 5000).unwrap()));
    report("store.list(AllInboxes, 200) roh", time(5, || s.list(&MessageFilter::AllInboxes, None, 200).unwrap()));
    report("store.list(Unread, 100000).len() (Zähler)", time(5, || s.list(&MessageFilter::Unread, None, 100_000).unwrap().len()));
    report("store.list(Flagged, 100000).len() (Zähler)", time(5, || s.list(&MessageFilter::Flagged, None, 100_000).unwrap().len()));
    report("store.sent_recipients", time(5, || s.sent_recipients().unwrap()));
    report("store.own_addresses", time(5, || s.own_addresses().unwrap()));
    report("home::important", time(5, || crate::home::important(&s).unwrap()));
    report("home::needs_reply", time(5, || crate::home::needs_reply(&s).unwrap()));
    report("home::awaiting", time(5, || crate::home::awaiting(&s).unwrap()));
    report("home::news", time(5, || crate::home::news(&s).unwrap()));
    report("store.categories", time(5, || s.categories().unwrap()));
    report("store.unread_in_inbox(1)", time(5, || s.unread_in_inbox(1).unwrap()));
    let rows = s.list(&MessageFilter::AllInboxes, None, 5000).unwrap();
    report("threads::assign 5000", time(5, || crate::threads::assign(&rows)));
    report("chips::load + recipients::all_mine", time(5, || (crate::chips::load(&s), crate::recipients::all_mine(&s))));
    let palette = crate::theme::category_palette();
    let now = chrono::Local::now();
    drop(s);
    report("engine.row() für 5000 Zeilen", time(5, || rows.iter().map(|m| e.row(m, &palette, now)).collect::<Vec<_>>()));
    let s = e.store();
    let mut st = s.conn.prepare("EXPLAIN QUERY PLAN SELECT m.id FROM messages m JOIN folders f ON f.id=m.folder_id WHERE m.expunge=0 AND f.role='inbox' AND m.seen=0 AND m.id NOT IN (SELECT message_id FROM snoozes) ORDER BY m.date DESC LIMIT 100000").unwrap();
    let plan: Vec<String> = st.query_map([], |r| r.get::<_, String>(3)).unwrap().map(|r| r.unwrap()).collect();
    println!("PERF | Plan Ungelesen: {plan:?}");
}

/// Welche Teile der Suche Zeit kosten (SQL direkt).
#[test]
#[ignore = "Zeitmessung, läuft nur auf Wunsch"]
fn measure_search_variants() {
    let dir = tempfile::tempdir().unwrap();
    let e = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    fill(&e, 3);
    while !e.search_index_step(2000).unwrap().done {}
    let s = e.store();
    let base = "SELECT m.id FROM messages m JOIN folders f ON f.id=m.folder_id WHERE m.expunge=0 AND f.role NOT IN ('trash','junk') AND m.id NOT IN (SELECT message_id FROM snoozes) AND ";
    let q = |name: &str, cond: &str| {
        let sql = format!("{base}{cond} ORDER BY m.date DESC LIMIT 5000");
        let mut n = 0;
        let t = time(5, || {
            let mut st = s.conn.prepare(&sql).unwrap();
            n = st.query_map([], |r| r.get::<_, i64>(0)).unwrap().count();
        });
        report(&format!("{name} ({n})"), t);
    };
    q("nur Filter, ohne Suche", "1=1");
    q("LIKE Betreff+Absender", "(m.subject LIKE '%anlage%' OR m.from_name LIKE '%anlage%' OR m.from_email LIKE '%anlage%')");
    q("LIKE Betreff+Absender+Vorschau", "(m.subject LIKE '%anlage%' OR m.from_name LIKE '%anlage%' OR m.from_email LIKE '%anlage%' OR m.preview LIKE '%anlage%')");
    q("nur Index (Wortanfang)", "m.id IN (SELECT rowid FROM mail_fts WHERE mail_fts MATCH '\"anlage\"*')");
    q("Index + LIKE Betreff/Absender", "(m.subject LIKE '%anlage%' OR m.from_name LIKE '%anlage%' OR m.from_email LIKE '%anlage%' OR m.id IN (SELECT rowid FROM mail_fts WHERE mail_fts MATCH '\"anlage\"*'))");
    q("nur Index, seltenes Wort", "m.id IN (SELECT rowid FROM mail_fts WHERE mail_fts MATCH '\"xyzunbekannt\"*')");
    q("Index Alarmanlage", "m.id IN (SELECT rowid FROM mail_fts WHERE mail_fts MATCH '\"alarmanlage\"*')");
    drop(s);
    let wal = std::fs::metadata(dir.path().join("mail42.sqlite-wal")).map(|m| m.len()).unwrap_or(0);
    println!("PERF | WAL nach Indexaufbau: {} MB", wal / 1_000_000);
    report("messages Überall „xyzunbekannt“", time(5, || e.messages("everything".into(), Some("xyzunbekannt".into())).unwrap()));
    report("messages_first Überall „xyzunbekannt“", time(5, || e.messages_first("everything".into(), Some("xyzunbekannt".into()), 200).unwrap()));
    e.store().conn.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);").unwrap();
    report("nach Checkpoint: messages Überall „xyzunbekannt“", time(5, || e.messages("everything".into(), Some("xyzunbekannt".into())).unwrap()));
    report("nach Checkpoint: Liste Alle Eingänge", time(5, || e.messages("all-inboxes".into(), None).unwrap()));
    println!("PERF | fts_query: {:?}", crate::mime::fts_query("Alarmanlage"));
}

/// Startseite in Einzelteilen.
#[test]
#[ignore = "Zeitmessung, läuft nur auf Wunsch"]
fn measure_home_parts() {
    let dir = tempfile::tempdir().unwrap();
    let e = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    fill(&e, 3);
    let settings = e.settings();
    let s = e.reader();
    for kind in ["reply", "inbox", "unread", "news", "waiting", "drafts", "flagged", "important", "invoices", "invites", "newsletters"] {
        report(&format!("home rows_for {kind}"), time(5, || crate::home::rows_for_pub(&s, kind).unwrap()));
    }
    report("home layout", time(5, || crate::home::layout(&s)));
    report("calendar agenda 7", time(5, || crate::calendar::agenda(&s, 7, chrono::Local::now().date_naive()).unwrap()));
    report("home chips", time(5, || crate::home::chips_pub(&s).unwrap()));
    report("home build gesamt", time(5, || crate::home::build(&s, &settings).unwrap()));
    println!("PERF | Kacheln: {:?}", crate::home::layout(&s).iter().map(|i| i.kind.clone()).collect::<Vec<_>>());
}

/// Nach dem Indexaufbau: Lese-Leitung gegen Schreib-Leitung, gleiche Abfrage.
#[test]
#[ignore = "Zeitmessung, läuft nur auf Wunsch"]
fn measure_reader_after_index() {
    use crate::store::MessageFilter;
    let dir = tempfile::tempdir().unwrap();
    let e = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    fill(&e, 3);
    report("vor Index: reader list AllInboxes 5000", time(5, || e.reader().list(&MessageFilter::AllInboxes, None, 5000).unwrap()));
    report("vor Index: writer list AllInboxes 5000", time(5, || e.store().list(&MessageFilter::AllInboxes, None, 5000).unwrap()));
    while !e.search_index_step(2000).unwrap().done {}
    report("nach Index: reader list AllInboxes 5000", time(5, || e.reader().list(&MessageFilter::AllInboxes, None, 5000).unwrap()));
    report("nach Index: writer list AllInboxes 5000", time(5, || e.store().list(&MessageFilter::AllInboxes, None, 5000).unwrap()));
    report("nach Index: reader Suche xyzunbekannt Überall", time(5, || e.reader().list(&MessageFilter::Everything, Some("xyzunbekannt"), 5000).unwrap()));
    report("nach Index: writer Suche xyzunbekannt Überall", time(5, || e.store().list(&MessageFilter::Everything, Some("xyzunbekannt"), 5000).unwrap()));
    report("nach Index: messages Überall xyzunbekannt", time(5, || e.messages("everything".into(), Some("xyzunbekannt".into())).unwrap()));
    report("nach Index: messages all-inboxes", time(5, || e.messages("all-inboxes".into(), None).unwrap()));
    let r = e.reader();
    let mut st = r.conn.prepare("EXPLAIN QUERY PLAN SELECT m.id FROM messages m JOIN folders f ON f.id=m.folder_id WHERE m.expunge=0 AND f.role NOT IN ('trash','junk') AND m.id NOT IN (SELECT message_id FROM snoozes) AND (m.subject LIKE '%x%' OR m.preview LIKE '%x%' OR m.id IN (SELECT rowid FROM mail_fts WHERE mail_fts MATCH '\"x\"*')) ORDER BY m.date DESC LIMIT 5000").unwrap();
    let plan: Vec<String> = st.query_map([], |r| r.get::<_, String>(3)).unwrap().map(|r| r.unwrap()).collect();
    println!("PERF | Plan: {plan:?}");
}

/// Was Android nach jeder Aktion (Löschen, Verschieben, Gelesen) im Kern abfragt, Teil für Teil.
#[test]
#[ignore]
fn measure_refresh_parts() {
    let dir = tempfile::tempdir().unwrap();
    let e = MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap();
    fill(&e, 3);
    while !e.search_index_step(2000).unwrap().done {}
    let ids: Vec<i64> = e.accounts().unwrap().iter().map(|a| a.id).collect();
    report("accounts", time(5, || e.accounts().unwrap()));
    report("account_brand alle", time(5, || for id in &ids { e.account_brand(*id).unwrap(); }));
    report("sidebar", time(5, || e.sidebar().unwrap()));
    report("home", time(5, || e.home(true).unwrap()));
    report("has_my_addresses", time(5, || e.has_my_addresses()));
    report("big_thought_suggestions(3)", time(5, || e.big_thought_suggestions(3).unwrap()));
    report("messages all-inboxes (5000)", time(5, || e.messages("all-inboxes".into(), None).unwrap()));
    report("messages_first all-inboxes 200", time(5, || e.messages_first("all-inboxes".into(), None, 200).unwrap()));
    report("messages_first all-inboxes 800", time(5, || e.messages_first("all-inboxes".into(), None, 800).unwrap()));
    report("mails_to_notify", time(5, || e.mails_to_notify()));
    report("ai_setup", time(5, || e.ai_setup()));
    report("cleanup_hint", time(5, || e.cleanup_hint()));
    report("cleanup_last", time(5, || e.cleanup_last()));
}
