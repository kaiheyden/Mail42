//! Demo-Konto mit Beispielmails, damit man Mail42 ohne echtes Postfach
//! ausprobieren kann. Alle Adressen sind erfunden (Endung .example).

use chrono::{Duration, Local, TimeZone};

use crate::error::Result;
use crate::mime;
use crate::model::{AccountKind, FolderRole, Security};
use crate::store::{NewMessage, Store};

struct DemoMail {
    folder: FolderRole,
    from: &'static str,
    to: &'static str,
    subject: &'static str,
    /// Minuten vor jetzt.
    minutes_ago: i64,
    seen: bool,
    flagged: bool,
    answered: bool,
    keywords: &'static [&'static str],
    extra_headers: &'static str,
    body: Body,
}

enum Body {
    Text(&'static str),
    Html(&'static str),
    WithPdf(&'static str, &'static str),
    WithInvite(&'static str),
}

const ME: &str = "Kai Muster <kai@mail42.example>";

fn mails() -> Vec<DemoMail> {
    vec![
        DemoMail {
            folder: FolderRole::Inbox,
            from: "Anna Schmidt <anna.schmidt@bau-schmidt.example>",
            to: ME,
            subject: "Angebot Videoüberwachung Lagerhalle",
            minutes_ago: 38,
            seen: false,
            flagged: true,
            answered: false,
            keywords: &["Kunde"],
            extra_headers: "",
            body: Body::Text(
                "Hallo Herr Muster,\n\nvielen Dank für den Termin gestern. Wie besprochen bräuchten wir das Angebot \
für die Videoüberwachung der Lagerhalle bis Freitag, damit es in die Budgetrunde kommt.\n\n\
Wichtig sind uns:\n- 6 Kameras außen, 2 innen\n- Aufzeichnung 14 Tage\n- Zugriff per App für zwei Personen\n\n\
Können Sie das bis Freitag schaffen?\n\nViele Grüße\nAnna Schmidt\nBau Schmidt GmbH",
            ),
        },
        DemoMail {
            folder: FolderRole::Inbox,
            from: "Elektro Großhandel Süd <buchhaltung@eg-sued.example>",
            to: ME,
            subject: "Rechnung 2026-11873",
            minutes_ago: 95,
            seen: false,
            flagged: false,
            answered: false,
            keywords: &["Rechnung"],
            extra_headers: "",
            body: Body::WithPdf(
                "Sehr geehrte Damen und Herren,\n\nanbei erhalten Sie unsere Rechnung 2026-11873 über 1.284,60 EUR. \
Zahlbar bis 14.12.2026 ohne Abzug.\n\nMit freundlichen Grüßen\nIhre Buchhaltung",
                "Rechnung_2026-11873.pdf",
            ),
        },
        DemoMail {
            folder: FolderRole::Inbox,
            from: "Thomas Weber <t.weber@stadtwerke-nord.example>",
            to: ME,
            subject: "Einladung: Baubesprechung Neubau Kita, Do 10:00",
            minutes_ago: 60 * 5,
            seen: false,
            flagged: false,
            answered: false,
            keywords: &[],
            extra_headers: "",
            body: Body::WithInvite(
                "Hallo zusammen,\n\nich lade euch zur Baubesprechung für den Neubau der Kita ein. Thema ist unter \
anderem die Einbruchmeldeanlage und die Zutrittskontrolle.\n\nGruß\nThomas",
            ),
        },
        DemoMail {
            folder: FolderRole::Inbox,
            from: "Markus Becker <m.becker@becker-logistik.example>",
            to: ME,
            subject: "Re: Wartungstermin Alarmanlage",
            minutes_ago: 60 * 26,
            seen: true,
            flagged: false,
            answered: false,
            keywords: &["Kunde"],
            extra_headers: "In-Reply-To: <wartung-1@mail42.example>\r\n",
            body: Body::Text(
                "Hallo Kai,\n\nder kommende Dienstag passt uns grundsätzlich. Können eure Techniker schon um 7 Uhr da sein? \
Dann ist die Halle noch leer.\n\nBeste Grüße\nMarkus Becker\nLeiter Haustechnik\nLogistik Becker GmbH\nTelefon 0000 12345\n\n\
Am 27.11.2026 um 09:14 schrieb Kai Muster <kai@mail42.example>:\n\
> Hallo Markus,\n>\n> wir würden die jährliche Wartung gern im Dezember machen. Passt euch der kommende Dienstag?\n>\n\
> Viele Grüße\n> Kai\n>\n> Markus Becker schrieb am 25.11.2026 um 16:02 Uhr:\n\
>> Hallo Kai,\n>>\n>> wann steht bei uns die nächste Wartung der Alarmanlage an?\n>>\n>> Gruß\n>> Markus\n",
            ),
        },
        DemoMail {
            folder: FolderRole::Inbox,
            from: "Sicherheitstechnik aktuell <news@sicherheit-aktuell.example>",
            to: ME,
            subject: "Neue Norm für Videoüberwachung: Was Errichter jetzt wissen müssen",
            minutes_ago: 60 * 7,
            seen: false,
            flagged: false,
            answered: false,
            keywords: &[],
            extra_headers: "List-Unsubscribe: <mailto:abmelden@sicherheit-aktuell.example>\r\n",
            body: Body::Html(
                "<table width=\"100%\" style=\"font-family:Arial,sans-serif;max-width:600px\"><tr><td>\
<img src=\"https://sicherheit-aktuell.example/logo.png\" alt=\"Logo\" width=\"160\">\
<h2 style=\"color:#13315c\">Die Woche in der Sicherheitstechnik</h2>\
<p>Die überarbeitete Norm für Videoüberwachungsanlagen bringt neue Anforderungen an Planung und Dokumentation. \
Wir fassen die wichtigsten Änderungen zusammen.</p>\
<p><a href=\"https://sicherheit-aktuell.example/norm\">Weiterlesen</a></p>\
<p style=\"color:#888;font-size:12px\">Sie erhalten diesen Newsletter, weil Sie ihn abonniert haben.</p>\
</td></tr></table>",
            ),
        },
        DemoMail {
            folder: FolderRole::Inbox,
            from: "Julia Hoffmann <julia.hoffmann@mail42.example>",
            to: ME,
            subject: "Urlaubsplanung 2027",
            minutes_ago: 60 * 30,
            seen: true,
            flagged: false,
            answered: true,
            keywords: &["Intern"],
            extra_headers: "",
            body: Body::Text(
                "Hi Kai,\n\nbitte trag deine Urlaubswünsche für 2027 bis Mitte Dezember in die Liste ein. \
Danke!\n\nJulia",
            ),
        },
        DemoMail {
            folder: FolderRole::Inbox,
            from: "Lager <lager@mail42.example>",
            to: ME,
            subject: "Lieferung Kameras verschiebt sich auf Mittwoch",
            minutes_ago: 60 * 50,
            seen: true,
            flagged: false,
            answered: false,
            keywords: &["Intern"],
            extra_headers: "",
            body: Body::Text("Kurze Info: Die Lieferung der 12 Dome-Kameras kommt erst am Mittwoch.\n\nGruß aus dem Lager"),
        },
        DemoMail {
            folder: FolderRole::Inbox,
            from: "Paketdienst <versand@paket.example>",
            to: ME,
            subject: "Ihre Sendung ist unterwegs",
            minutes_ago: 60 * 75,
            seen: true,
            flagged: false,
            answered: false,
            keywords: &[],
            extra_headers: "List-Unsubscribe: <mailto:ab@paket.example>\r\n",
            body: Body::Text("Ihre Sendung 00340434 wird morgen zwischen 9 und 13 Uhr zugestellt."),
        },
        DemoMail {
            folder: FolderRole::Inbox,
            from: "Steuerbüro Lindner <kanzlei@lindner-steuer.example>",
            to: ME,
            subject: "Belege für November",
            minutes_ago: 60 * 24 * 4,
            seen: true,
            flagged: true,
            answered: false,
            keywords: &[],
            extra_headers: "",
            body: Body::Text(
                "Guten Tag Herr Muster,\n\nbitte senden Sie uns die Belege für November bis zum 10. Dezember.\n\n\
Freundliche Grüße\nSteuerbüro Lindner",
            ),
        },
        DemoMail {
            folder: FolderRole::Inbox,
            from: "Online-Shop Technik <rechnung@technik-shop.example>",
            to: ME,
            subject: "Ihre Bestellung 302-1182 – Rechnung",
            minutes_ago: 60 * 24 * 9,
            seen: true,
            flagged: false,
            answered: false,
            keywords: &[],
            extra_headers: "",
            body: Body::WithPdf("Vielen Dank für Ihre Bestellung. Die Rechnung finden Sie im Anhang.", "Rechnung_302-1182.pdf"),
        },
        DemoMail {
            folder: FolderRole::Sent,
            from: ME,
            to: "Markus Becker <m.becker@becker-logistik.example>",
            subject: "Wartungstermin Alarmanlage",
            minutes_ago: 60 * 24 * 3,
            seen: true,
            flagged: false,
            answered: false,
            keywords: &[],
            extra_headers: "Message-ID: <wartung-1@mail42.example>\r\n",
            body: Body::Text("Hallo Markus,\nwir würden die jährliche Wartung gern im Dezember machen.\nGruß Kai"),
        },
        DemoMail {
            folder: FolderRole::Sent,
            from: ME,
            to: "Anna Schmidt <anna.schmidt@bau-schmidt.example>",
            subject: "Termin Besichtigung Lagerhalle",
            minutes_ago: 60 * 24 * 6,
            seen: true,
            flagged: false,
            answered: false,
            keywords: &[],
            extra_headers: "",
            body: Body::Text("Hallo Frau Schmidt,\nwie wäre Donnerstag um 14 Uhr?\nViele Grüße\nKai Muster"),
        },
        DemoMail {
            folder: FolderRole::Sent,
            from: ME,
            to: "Jonas Weber <j.weber@weber-elektro.example>",
            subject: "Angebot Zutrittskontrolle Bürogebäude",
            minutes_ago: 60 * 24 * 2,
            seen: true,
            flagged: false,
            answered: false,
            keywords: &[],
            extra_headers: "",
            body: Body::Text("Hallo Herr Weber,\nanbei wie besprochen unser Angebot für die Zutrittskontrolle. Passt Ihnen der Zeitplan?\nViele Grüße\nKai Muster"),
        },
        DemoMail {
            folder: FolderRole::Drafts,
            from: ME,
            to: "Anna Schmidt <anna.schmidt@bau-schmidt.example>",
            subject: "Angebot Videoüberwachung (Entwurf)",
            minutes_ago: 20,
            seen: true,
            flagged: false,
            answered: false,
            keywords: &[],
            extra_headers: "",
            body: Body::Text("Sehr geehrte Frau Schmidt,\n\nanbei unser Angebot …"),
        },
        DemoMail {
            folder: FolderRole::Archive,
            from: "Bau Schmidt GmbH <info@bau-schmidt.example>",
            to: ME,
            subject: "Auftragsbestätigung Brandmeldeanlage",
            minutes_ago: 60 * 24 * 40,
            seen: true,
            flagged: false,
            answered: false,
            keywords: &["Kunde"],
            extra_headers: "",
            body: Body::Text("Hiermit bestätigen wir den Auftrag für die Brandmeldeanlage."),
        },
    ]
}

fn rfc2822(ts: i64) -> String {
    Local
        .timestamp_opt(ts, 0)
        .single()
        .unwrap_or_else(Local::now)
        .format("%a, %d %b %Y %H:%M:%S %z")
        .to_string()
}

fn build_raw(m: &DemoMail, ts: i64, n: usize) -> Vec<u8> {
    let mut h = format!(
        "From: {}\r\nTo: {}\r\nSubject: {}\r\nDate: {}\r\nMIME-Version: 1.0\r\n{}",
        encode_header(m.from),
        encode_header(m.to),
        encode_header(m.subject),
        rfc2822(ts),
        m.extra_headers
    );
    if !m.extra_headers.contains("Message-ID") {
        h.push_str(&format!("Message-ID: <demo-{n}@mail42.example>\r\n"));
    }
    let body = match &m.body {
        Body::Text(t) => format!("Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: 8bit\r\n\r\n{}", crlf(t)),
        Body::Html(html) => format!("Content-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: 8bit\r\n\r\n{html}"),
        Body::WithPdf(t, name) => format!(
            "Content-Type: multipart/mixed; boundary=\"b1\"\r\n\r\n--b1\r\nContent-Type: text/plain; charset=utf-8\r\n\
Content-Transfer-Encoding: 8bit\r\n\r\n{}\r\n--b1\r\nContent-Type: application/pdf; name=\"{name}\"\r\n\
Content-Disposition: attachment; filename=\"{name}\"\r\nContent-Transfer-Encoding: base64\r\n\r\n\
JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2Jq\r\n\
CjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFszIDAgUl0gL0NvdW50IDEgPj4KZW5kb2Jq\r\n\
CjMgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCA1OTUg\r\n\
ODQyXSAvQ29udGVudHMgNCAwIFIgL1Jlc291cmNlcyA8PCAvRm9udCA8PCAvRjEgNSAwIFIgPj4g\r\n\
Pj4gPj4KZW5kb2JqCjQgMCBvYmoKPDwgL0xlbmd0aCAxNjEgPj4Kc3RyZWFtCkJUIC9GMSAyMiBU\r\n\
ZiA2MCA3NjAgVGQgKFJlY2hudW5nKSBUaiAwIC0zNCBUZCAvRjEgMTIgVGYgKEJlaXNwaWVsIGF1\r\n\
cyBkZW0gRGVtby1Qb3N0ZmFjaCB2b24gTWFpbDQyKSBUaiAwIC0yMiBUZCAoQmV0cmFnOiAxLjI4\r\n\
NCw2MCBFVVIsIHphaGxiYXIgaW4gMTQgVGFnZW4pIFRqIEVUCmVuZHN0cmVhbQplbmRvYmoKNSAw\r\n\
IG9iago8PCAvVHlwZSAvRm9udCAvU3VidHlwZSAvVHlwZTEgL0Jhc2VGb250IC9IZWx2ZXRpY2Eg\r\n\
Pj4KZW5kb2JqCnhyZWYKMCA2CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDAwOSAwMDAwMCBu\r\n\
IAowMDAwMDAwMDU4IDAwMDAwIG4gCjAwMDAwMDAxMTUgMDAwMDAgbiAKMDAwMDAwMDI0MSAwMDAw\r\n\
MCBuIAowMDAwMDAwNDUzIDAwMDAwIG4gCnRyYWlsZXIKPDwgL1NpemUgNiAvUm9vdCAxIDAgUiA+\r\n\
PgpzdGFydHhyZWYKNTIzCiUlRU9GCg==\r\n--b1--\r\n",
            crlf(t)
        ),
        Body::WithInvite(t) => {
            let start = Local::now() + Duration::days(3);
            let dt = start.format("%Y%m%d").to_string();
            format!(
                "Content-Type: multipart/mixed; boundary=\"b2\"\r\n\r\n--b2\r\nContent-Type: text/plain; charset=utf-8\r\n\
Content-Transfer-Encoding: 8bit\r\n\r\n{}\r\n--b2\r\nContent-Type: text/calendar; method=REQUEST; charset=utf-8\r\n\r\n\
BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Mail42//Demo//DE\r\nMETHOD:REQUEST\r\nBEGIN:VEVENT\r\nUID:demo-kita@mail42.example\r\n\
DTSTART:{dt}T090000Z\r\nDTEND:{dt}T103000Z\r\nSUMMARY:Baubesprechung Neubau Kita\r\nLOCATION:Baubüro Kita Nord\\, Parkweg 2\r\n\
ORGANIZER;CN=Thomas Weber:mailto:t.weber@stadtwerke-nord.example\r\n\
ATTENDEE;CN=Kai Muster;PARTSTAT=NEEDS-ACTION;RSVP=TRUE:mailto:kai@mail42.example\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n--b2--\r\n",
                crlf(t)
            )
        }
    };
    format!("{h}{body}").into_bytes()
}

fn crlf(s: &str) -> String {
    s.replace('\n', "\r\n")
}

/// Kopfzeilen mit Umlauten nach RFC 2047 kodieren.
fn encode_header(v: &str) -> String {
    use base64::Engine as _;
    if v.is_ascii() {
        return v.to_string();
    }
    // Name und Adresse trennen, damit die Adresse lesbar bleibt.
    if let (Some(lt), true) = (v.find('<'), v.ends_with('>')) {
        let name = v[..lt].trim();
        return format!(
            "=?utf-8?B?{}?= {}",
            base64::engine::general_purpose::STANDARD.encode(name.as_bytes()),
            &v[lt..]
        );
    }
    format!(
        "=?utf-8?B?{}?=",
        base64::engine::general_purpose::STANDARD.encode(v.as_bytes())
    )
}

pub(crate) fn create(store: &Store) -> Result<i64> {
    let account_id = store.insert_account(
        AccountKind::Demo,
        "Demo-Postfach",
        "kai@mail42.example",
        "#8E4EC6",
        "",
        0,
        Security::Tls,
        "",
        "",
        0,
        Security::Tls,
    )?;
    let folders = [
        (FolderRole::Inbox, "INBOX", "Posteingang"),
        (FolderRole::Drafts, "Drafts", "Entwürfe"),
        (FolderRole::Sent, "Sent", "Gesendet"),
        (FolderRole::Archive, "Archive", "Archiv"),
        (FolderRole::Trash, "Trash", "Papierkorb"),
    ];
    let mut ids = std::collections::HashMap::new();
    for (role, path, name) in folders {
        ids.insert(
            role,
            store.upsert_folder(account_id, path, name, role, 0, "/")?,
        );
    }
    store.upsert_folder(
        account_id,
        "Projekte",
        "Projekte",
        FolderRole::Other,
        0,
        "/",
    )?;
    let kita = store.upsert_folder(
        account_id,
        "Projekte/Kita Nord",
        "Kita Nord",
        FolderRole::Other,
        1,
        "/",
    )?;

    let now = chrono::Utc::now().timestamp();
    for (n, m) in mails().iter().enumerate() {
        let ts = now - m.minutes_ago * 60;
        let raw = build_raw(m, ts, n);
        let parsed = mime::summarize(&raw, ts);
        let keywords: Vec<String> = m.keywords.iter().map(|k| k.to_string()).collect();
        store.insert_message(
            account_id,
            ids[&m.folder],
            &NewMessage {
                uid: (n + 1) as u32,
                parsed: &parsed,
                seen: m.seen,
                flagged: m.flagged,
                answered: m.answered,
                keywords: &keywords,
                raw: Some(&raw),
            },
        )?;
    }
    // Zwei ältere Mails liegen schon im Projektordner. Daran lernt „Mails in Ordner sortieren“,
    // wohin neue Mails desselben Absenders gehören.
    let filed = [
        (
            "Baubeginn Kita Nord",
            "Hallo Kai,\n\nder Baubeginn ist bestätigt.\n\nGruß\nThomas",
            60 * 24 * 12,
        ),
        (
            "Pläne Kita Nord, Stand November",
            "Hallo Kai,\n\nanbei der aktuelle Stand der Pläne.\n\nGruß\nThomas",
            60 * 24 * 6,
        ),
    ];
    for (n, (subject, text, minutes_ago)) in filed.into_iter().enumerate() {
        let m = DemoMail {
            folder: FolderRole::Other,
            from: "Thomas Weber <t.weber@stadtwerke-nord.example>",
            to: ME,
            subject,
            minutes_ago,
            seen: true,
            flagged: false,
            answered: false,
            keywords: &[],
            extra_headers: "",
            body: Body::Text(text),
        };
        let ts = now - m.minutes_ago * 60;
        let raw = build_raw(&m, ts, 900 + n);
        let parsed = mime::summarize(&raw, ts);
        store.insert_message(
            account_id,
            kita,
            &NewMessage {
                uid: (n + 1) as u32,
                parsed: &parsed,
                seen: true,
                flagged: false,
                answered: false,
                keywords: &[],
                raw: Some(&raw),
            },
        )?;
    }
    store.set_last_sync(account_id, now)?;
    Ok(account_id)
}
