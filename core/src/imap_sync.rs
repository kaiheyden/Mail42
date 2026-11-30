//! IMAP-Abgleich: Ordner und Mails vom Server holen und lokal speichern.
//!
//! Phase 0: einfacher, robuster Abgleich ohne Dauerverbindung. Die neuesten
//! Mails pro Ordner werden geholt, Lese- und Markierungsstatus abgeglichen,
//! lokale Änderungen zurückgeschrieben. IDLE (Push) und QRESYNC folgen.

use std::collections::{BTreeSet, HashSet};
use std::net::TcpStream;
use std::sync::Mutex;

use imap::{ClientBuilder, ConnectionMode, Session, TlsKind};

use crate::error::{Mail42Error, Result};
use crate::mime;
use crate::model::{FolderRole, Security};
use crate::store::{AccountRow, NewMessage, Store};

type Conn = imap::Connection;

/// Wie viele der neuesten Mails pro Ordner offline gehalten werden.
fn keep_count(role: FolderRole) -> usize {
    match role {
        FolderRole::Inbox | FolderRole::Sent => 500,
        FolderRole::Trash | FolderRole::Junk => 50,
        _ => 200,
    }
}

/// Mails bis zu dieser Größe werden beim Abgleich komplett geladen,
/// größere erst beim Öffnen.
const FULL_FETCH_LIMIT: u32 = 2 * 1024 * 1024;

pub(crate) struct ConnectParams<'a> {
    pub host: &'a str,
    pub port: u16,
    pub security: Security,
    pub username: &'a str,
    pub password: &'a str,
}

pub(crate) fn connect(p: &ConnectParams<'_>) -> Result<Session<Conn>> {
    if p.host.trim().is_empty() {
        return Err(Mail42Error::InvalidInput("IMAP-Server fehlt".into()));
    }
    // Erreichbarkeit vorab prüfen, damit falsche Server schnell auffallen.
    let addr = format!("{}:{}", p.host.trim(), p.port);
    let sock = std::net::ToSocketAddrs::to_socket_addrs(&addr)
        .map_err(|e| Mail42Error::Connection(format!("{} nicht gefunden ({e})", p.host)))?
        .next()
        .ok_or_else(|| Mail42Error::Connection(format!("{} nicht gefunden", p.host)))?;
    TcpStream::connect_timeout(&sock, std::time::Duration::from_secs(10))
        .map_err(|e| Mail42Error::Connection(format!("{addr} antwortet nicht ({e})")))?;

    let mode = match p.security {
        Security::Tls => ConnectionMode::Tls,
        Security::StartTls => ConnectionMode::StartTls,
        Security::None => ConnectionMode::Plaintext,
    };
    let client = ClientBuilder::new(p.host.trim(), p.port)
        .mode(mode)
        .tls_kind(TlsKind::Native)
        .connect()
        .map_err(|e| Mail42Error::Connection(e.to_string()))?;
    client
        .login(p.username, p.password)
        .map_err(|(e, _)| Mail42Error::Authentication(e.to_string()))
}

pub(crate) fn connect_account(store: &Mutex<Store>, account: &AccountRow) -> Result<Session<Conn>> {
    let password = {
        let s = store.lock().unwrap();
        crate::secrets::password(&s, account.id)?
    };
    connect(&ConnectParams {
        host: &account.imap_host,
        port: account.imap_port,
        security: account.imap_security,
        username: &account.username,
        password: &password,
    })
}

fn conn_err(e: imap::Error) -> Mail42Error {
    Mail42Error::Connection(e.to_string())
}

/// Gleicht ein Konto ab und liefert die Zahl neuer Mails.
pub(crate) fn sync_account(store: &Mutex<Store>, account: &AccountRow) -> Result<u32> {
    let mut session = connect_account(store, account)?;
    let result = sync_with_session(store, account, &mut session);
    let _ = session.logout();
    if result.is_ok() {
        store
            .lock()
            .unwrap()
            .set_last_sync(account.id, chrono::Utc::now().timestamp())?;
    }
    result
}

fn sync_with_session(
    store: &Mutex<Store>,
    account: &AccountRow,
    session: &mut Session<Conn>,
) -> Result<u32> {
    push_pending_flags(store, account, session)?;

    // 1. Ordner
    let names = session.list(Some(""), Some("*")).map_err(conn_err)?;
    let mut folders: Vec<(i64, String, FolderRole)> = vec![];
    for name in names.iter() {
        let attrs: Vec<String> = name
            .attributes()
            .iter()
            .map(|a| format!("{a:?}").to_lowercase())
            .collect();
        if attrs
            .iter()
            .any(|a| a.contains("noselect") || a.contains("nonexistent"))
        {
            continue;
        }
        let path = name.name().to_string();
        let delim = name.delimiter().unwrap_or("/");
        let role = detect_role(&path, delim, &attrs);
        let depth = if role == FolderRole::Other {
            path.matches(delim).count() as u32
        } else {
            0
        };
        let display = display_name(&path, delim, role);
        let id = store
            .lock()
            .unwrap()
            .upsert_folder(account.id, &path, &display, role, depth, delim)?;
        folders.push((id, path, role));
    }
    folders.sort_by_key(|f| f.2.order());

    // 2. Mails pro Ordner
    let mut new_total = 0;
    for (folder_id, path, role) in folders {
        let mailbox = match session.examine(&path) {
            Ok(m) => m,
            Err(_) => continue, // Ordner kann zwischenzeitlich gelöscht worden sein.
        };
        {
            let s = store.lock().unwrap();
            s.reset_folder_if_uidvalidity_changed(folder_id, mailbox.uid_validity.unwrap_or(0))?;
        }
        let server_uids: BTreeSet<u32> = if mailbox.exists == 0 {
            BTreeSet::new()
        } else {
            session
                .uid_search("ALL")
                .map_err(conn_err)?
                .into_iter()
                .collect()
        };
        let keep: Vec<u32> = server_uids
            .iter()
            .rev()
            .take(keep_count(role))
            .copied()
            .collect();
        let keep_set: HashSet<u32> = keep.iter().copied().collect();
        let known = store.lock().unwrap().known_uids(folder_id)?;

        // Auf dem Server gelöschte oder zu alte Mails lokal entfernen.
        let gone: Vec<i64> = known
            .iter()
            .filter(|(uid, _)| !keep_set.contains(uid))
            .map(|(_, id)| *id)
            .collect();
        if !gone.is_empty() {
            store.lock().unwrap().delete_messages(&gone)?;
        }

        // Status bekannter Mails auffrischen.
        let known_keep: Vec<u32> = keep
            .iter()
            .filter(|u| known.contains_key(u))
            .copied()
            .collect();
        for chunk in known_keep.chunks(500) {
            let fetches = session
                .uid_fetch(uid_set(chunk), "(UID FLAGS)")
                .map_err(conn_err)?;
            let s = store.lock().unwrap();
            for f in fetches.iter() {
                let Some(uid) = f.uid else { continue };
                if let Some(id) = known.get(&uid) {
                    let fl = Flags::from(f.flags());
                    s.update_flags(*id, fl.seen, fl.flagged, fl.answered, &fl.keywords)?;
                }
            }
        }

        // Neue Mails holen (neueste zuerst).
        let new_uids: Vec<u32> = keep
            .iter()
            .filter(|u| !known.contains_key(u))
            .copied()
            .collect();
        for chunk in new_uids.chunks(40) {
            let sizes = session
                .uid_fetch(uid_set(chunk), "(UID RFC822.SIZE)")
                .map_err(conn_err)?;
            #[allow(clippy::type_complexity)]
            let (small, large): (Vec<(u32, u32)>, Vec<(u32, u32)>) = sizes
                .iter()
                .filter_map(|f| f.uid.map(|u| (u, f.size.unwrap_or(0))))
                .partition(|(_, size)| *size <= FULL_FETCH_LIMIT);
            let small: Vec<u32> = small.into_iter().map(|(u, _)| u).collect();
            let large: Vec<u32> = large.into_iter().map(|(u, _)| u).collect();

            if !small.is_empty() {
                let fetches = session
                    .uid_fetch(uid_set(&small), "(UID FLAGS INTERNALDATE BODY.PEEK[])")
                    .map_err(conn_err)?;
                let s = store.lock().unwrap();
                for f in fetches.iter() {
                    let (Some(uid), Some(body)) = (f.uid, f.body()) else {
                        continue;
                    };
                    let fl = Flags::from(f.flags());
                    let parsed = mime::summarize(
                        body,
                        f.internal_date().map(|d| d.timestamp()).unwrap_or(0),
                    );
                    s.insert_message(
                        account.id,
                        folder_id,
                        &NewMessage {
                            uid,
                            parsed: &parsed,
                            seen: fl.seen,
                            flagged: fl.flagged,
                            answered: fl.answered,
                            keywords: &fl.keywords,
                            raw: Some(body),
                        },
                    )?;
                    new_total += 1;
                }
            }
            if !large.is_empty() {
                let fetches = session
                    .uid_fetch(
                        uid_set(&large),
                        "(UID FLAGS INTERNALDATE BODY.PEEK[HEADER])",
                    )
                    .map_err(conn_err)?;
                let s = store.lock().unwrap();
                for f in fetches.iter() {
                    let (Some(uid), Some(header)) = (f.uid, f.header()) else {
                        continue;
                    };
                    let fl = Flags::from(f.flags());
                    let mut parsed = mime::summarize(
                        header,
                        f.internal_date().map(|d| d.timestamp()).unwrap_or(0),
                    );
                    parsed.has_attachments = true;
                    s.insert_message(
                        account.id,
                        folder_id,
                        &NewMessage {
                            uid,
                            parsed: &parsed,
                            seen: fl.seen,
                            flagged: fl.flagged,
                            answered: fl.answered,
                            keywords: &fl.keywords,
                            raw: None,
                        },
                    )?;
                    new_total += 1;
                }
            }
        }
    }
    Ok(new_total)
}

/// Nur lokale Änderungen hochladen, ohne neue Mails zu holen.
pub(crate) fn push_only(store: &Mutex<Store>, account: &AccountRow) -> Result<()> {
    let mut session = connect_account(store, account)?;
    let r = push_pending_flags(store, account, &mut session);
    let _ = session.logout();
    r
}

/// Lokal geänderte Lese-/Markierungszustände zum Server schreiben.
fn push_pending_flags(
    store: &Mutex<Store>,
    account: &AccountRow,
    session: &mut Session<Conn>,
) -> Result<()> {
    let pending = store.lock().unwrap().pending_flags(account.id)?;
    let mut current: Option<String> = None;
    for (id, path, uid, seen, flagged) in pending {
        if current.as_deref() != Some(path.as_str()) {
            if session.select(&path).is_err() {
                continue;
            }
            current = Some(path.clone());
        }
        let set = uid.to_string();
        let seen_cmd = if seen {
            "+FLAGS.SILENT (\\Seen)"
        } else {
            "-FLAGS.SILENT (\\Seen)"
        };
        let flag_cmd = if flagged {
            "+FLAGS.SILENT (\\Flagged)"
        } else {
            "-FLAGS.SILENT (\\Flagged)"
        };
        session.uid_store(&set, seen_cmd).map_err(conn_err)?;
        session.uid_store(&set, flag_cmd).map_err(conn_err)?;
        store.lock().unwrap().clear_pending(id)?;
    }
    Ok(())
}

/// Eine einzelne große Mail beim Öffnen nachladen.
pub(crate) fn fetch_raw(
    store: &Mutex<Store>,
    account: &AccountRow,
    folder_path: &str,
    uid: u32,
) -> Result<Vec<u8>> {
    let mut session = connect_account(store, account)?;
    session.examine(folder_path).map_err(conn_err)?;
    let fetches = session
        .uid_fetch(uid.to_string(), "(UID BODY.PEEK[])")
        .map_err(conn_err)?;
    let raw = fetches
        .iter()
        .find_map(|f| f.body().map(|b| b.to_vec()))
        .ok_or_else(|| Mail42Error::NotFound("Nachricht auf dem Server".into()))?;
    let _ = session.logout();
    Ok(raw)
}

struct Flags {
    seen: bool,
    flagged: bool,
    answered: bool,
    keywords: Vec<String>,
}

impl From<&[imap::types::Flag<'_>]> for Flags {
    fn from(flags: &[imap::types::Flag<'_>]) -> Self {
        use imap::types::Flag;
        let mut out = Flags {
            seen: false,
            flagged: false,
            answered: false,
            keywords: vec![],
        };
        for f in flags {
            match f {
                Flag::Seen => out.seen = true,
                Flag::Flagged => out.flagged = true,
                Flag::Answered => out.answered = true,
                Flag::Custom(c) => {
                    if let Some(k) = category_keyword(c) {
                        out.keywords.push(k);
                    }
                }
                _ => {}
            }
        }
        out
    }
}

/// IMAP-Schlüsselwörter, die als Kategorie angezeigt werden. Systemwörter
/// ($Junk, $Forwarded, …) werden ausgeblendet; Thunderbird-Schlagwörter übersetzt.
fn category_keyword(k: &str) -> Option<String> {
    if k.starts_with('\\') {
        return None;
    }
    let lower = k.to_lowercase();
    let mapped = match lower.as_str() {
        "$label1" => Some("Wichtig"),
        "$label2" => Some("Arbeit"),
        "$label3" => Some("Privat"),
        "$label4" => Some("To-do"),
        "$label5" => Some("Später"),
        _ => None,
    };
    if let Some(m) = mapped {
        return Some(m.to_string());
    }
    if k.starts_with('$') || lower == "nonjunk" || lower == "junk" || lower == "notjunk" {
        return None;
    }
    Some(k.to_string())
}

/// UIDs als kompakte IMAP-Menge („1:5,9,12:14“).
pub(crate) fn uid_set(uids: &[u32]) -> String {
    let mut sorted: Vec<u32> = uids.to_vec();
    sorted.sort_unstable();
    sorted.dedup();
    let mut parts = vec![];
    let mut i = 0;
    while i < sorted.len() {
        let start = sorted[i];
        let mut end = start;
        while i + 1 < sorted.len() && sorted[i + 1] == end + 1 {
            i += 1;
            end = sorted[i];
        }
        parts.push(if start == end {
            start.to_string()
        } else {
            format!("{start}:{end}")
        });
        i += 1;
    }
    parts.join(",")
}

fn detect_role(path: &str, delim: &str, attrs: &[String]) -> FolderRole {
    if path.eq_ignore_ascii_case("INBOX") {
        return FolderRole::Inbox;
    }
    for a in attrs {
        match a.as_str() {
            "sent" => return FolderRole::Sent,
            "drafts" => return FolderRole::Drafts,
            "trash" => return FolderRole::Trash,
            "junk" => return FolderRole::Junk,
            "archive" => return FolderRole::Archive,
            _ => {}
        }
    }
    let leaf = decode_utf7(path.rsplit(delim).next().unwrap_or(path)).to_lowercase();
    // Nur Ordner auf oberster Ebene (oder direkt unter INBOX) bekommen eine Rolle.
    let top = !path.contains(delim)
        || path.to_uppercase().starts_with(&format!("INBOX{delim}"))
            && path.matches(delim).count() == 1;
    if !top {
        return FolderRole::Other;
    }
    match leaf.as_str() {
        "sent"
        | "sent items"
        | "sent messages"
        | "sent mail"
        | "gesendet"
        | "gesendete elemente"
        | "gesendete objekte"
        | "gesendete nachrichten" => FolderRole::Sent,
        "drafts" | "draft" | "entwürfe" | "entwuerfe" => FolderRole::Drafts,
        "trash"
        | "deleted"
        | "deleted items"
        | "deleted messages"
        | "papierkorb"
        | "gelöschte elemente"
        | "gelöschte objekte" => FolderRole::Trash,
        "junk" | "spam" | "junk e-mail" | "junk-e-mail" | "junk email" => FolderRole::Junk,
        "archive" | "archiv" | "archives" => FolderRole::Archive,
        _ => FolderRole::Other,
    }
}

fn display_name(path: &str, delim: &str, role: FolderRole) -> String {
    match role {
        FolderRole::Inbox => "Posteingang".into(),
        FolderRole::Sent => "Gesendet".into(),
        FolderRole::Drafts => "Entwürfe".into(),
        FolderRole::Trash => "Papierkorb".into(),
        FolderRole::Junk => "Werbung".into(),
        FolderRole::Archive => "Archiv".into(),
        FolderRole::Other => decode_utf7(path.rsplit(delim).next().unwrap_or(path)),
    }
}

/// Ordnernamen in IMAP sind „modified UTF-7“ kodiert (RFC 3501), z. B. „Entw&APw-rfe“.
pub(crate) fn decode_utf7(s: &str) -> String {
    use base64::Engine as _;
    let mut out = String::new();
    let mut rest = s;
    while let Some(start) = rest.find('&') {
        out.push_str(&rest[..start]);
        let after = &rest[start + 1..];
        let Some(end) = after.find('-') else {
            out.push_str(&rest[start..]);
            return out;
        };
        let chunk = &after[..end];
        if chunk.is_empty() {
            out.push('&');
        } else {
            let b64 = chunk.replace(',', "/");
            let engine = base64::engine::GeneralPurpose::new(
                &base64::alphabet::STANDARD,
                base64::engine::GeneralPurposeConfig::new()
                    .with_encode_padding(false)
                    .with_decode_padding_mode(base64::engine::DecodePaddingMode::Indifferent),
            );
            match engine.decode(b64.as_bytes()) {
                Ok(bytes) => {
                    let units: Vec<u16> = bytes
                        .chunks(2)
                        .filter(|c| c.len() == 2)
                        .map(|c| u16::from_be_bytes([c[0], c[1]]))
                        .collect();
                    out.push_str(&String::from_utf16_lossy(&units));
                }
                Err(_) => {
                    out.push('&');
                    out.push_str(chunk);
                    out.push('-');
                }
            }
        }
        rest = &after[end + 1..];
    }
    out.push_str(rest);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn utf7() {
        assert_eq!(decode_utf7("Entw&APw-rfe"), "Entwürfe");
        assert_eq!(decode_utf7("Gel&APY-schte Elemente"), "Gelöschte Elemente");
        assert_eq!(decode_utf7("A&-B"), "A&B");
        assert_eq!(decode_utf7("Plain"), "Plain");
    }

    #[test]
    fn uid_sets() {
        assert_eq!(uid_set(&[5, 1, 2, 3, 9, 12, 13]), "1:3,5,9,12:13");
        assert_eq!(uid_set(&[7]), "7");
    }

    #[test]
    fn roles() {
        assert_eq!(detect_role("INBOX", "/", &[]), FolderRole::Inbox);
        assert_eq!(
            detect_role("Gesendete Elemente", "/", &[]),
            FolderRole::Sent
        );
        assert_eq!(detect_role("INBOX.Sent", ".", &[]), FolderRole::Sent);
        assert_eq!(detect_role("Entw&APw-rfe", "/", &[]), FolderRole::Drafts);
        assert_eq!(detect_role("Projekte/Sent", "/", &[]), FolderRole::Other);
        assert_eq!(detect_role("Foo", "/", &["sent".into()]), FolderRole::Sent);
    }
}
