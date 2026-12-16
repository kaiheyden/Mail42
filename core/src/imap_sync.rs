//! IMAP-Abgleich: Ordner und Mails vom Server holen und lokal speichern.
//!
//! Phase 0: einfacher, robuster Abgleich ohne Dauerverbindung. Die neuesten
//! Mails pro Ordner werden geholt, Lese- und Markierungsstatus abgeglichen,
//! lokale Änderungen zurückgeschrieben. IDLE (Push) und QRESYNC folgen.

use rusqlite::OptionalExtension;
use std::collections::{BTreeSet, HashSet};
use std::net::TcpStream;
use std::sync::Mutex;

use std::collections::HashMap;
use std::time::{Duration, Instant};

use imap::Session;

use crate::error::{Mail42Error, Result};
use crate::mime;
use crate::model::{FolderRole, Security};
use crate::oauth::Credential;
use crate::store::{AccountRow, NewMessage, Store};

type Conn = imap::Connection;

/// Wie viele der neuesten Mails pro Ordner offline gehalten werden.
fn keep_count(role: FolderRole) -> usize {
    match role {
        FolderRole::Inbox | FolderRole::Sent => 5000,
        FolderRole::Trash | FolderRole::Junk => 300,
        _ => 3000,
    }
}

/// Von den neuesten so vielen Mails wird beim Abgleich der ganze Inhalt geholt (für Vorschau und
/// Suche im Text). Ältere kommen nur mit dem Kopf in die Liste, der Inhalt folgt beim Öffnen.
fn full_count(role: FolderRole) -> usize {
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
    pub credential: &'a Credential,
}

/// Google und Microsoft lassen Programme nicht mehr mit dem normalen Passwort an das Postfach. Statt der
/// knappen englischen Meldung des Servers sagt Mail42 dann, was zu tun ist.
pub(crate) fn password_hint(host: &str, server_text: &str) -> String {
    let host = host.trim().to_lowercase();
    if host.ends_with("gmail.com") || host.ends_with("googlemail.com") {
        return format!(
            "Google lässt Mail-Programme nicht mit dem normalen Passwort hinein. Lege unter \
             myaccount.google.com/apppasswords ein App-Passwort an (dafür muss die Bestätigung in zwei \
             Schritten eingeschaltet sein) und gib dieses 16-stellige Passwort hier ein. ({server_text})"
        );
    }
    if host.ends_with("office365.com") || host.ends_with("outlook.com") {
        return format!(
            "Microsoft lässt Mail-Programme meist nicht mit dem normalen Passwort hinein. Nutze die \
             Anmeldung mit Microsoft oder ein App-Passwort aus deinem Microsoft-Konto. ({server_text})"
        );
    }
    server_text.to_string()
}

pub(crate) fn connect(p: &ConnectParams<'_>) -> Result<Session<Conn>> {
    connect_with_socket(p).map(|(session, _)| session)
}

/// Höchstens so lange wird auf den Aufbau einer Verbindung gewartet.
const CONNECT_TIMEOUT: Duration = Duration::from_secs(8);
/// Antwortet der Server so lange gar nicht, gilt die Verbindung als tot.
const READ_TIMEOUT: Duration = Duration::from_secs(90);

/// Verbinden und anmelden. Dazu ein zweiter Griff auf dieselbe Leitung, über den sich die Wartezeit später
/// ändern lässt (für offen gehaltene Verbindungen).
pub(crate) fn connect_with_socket(p: &ConnectParams<'_>) -> Result<(Session<Conn>, TcpStream)> {
    if p.host.trim().is_empty() {
        return Err(Mail42Error::InvalidInput("IMAP-Server fehlt".into()));
    }
    // Erreichbarkeit vorab prüfen, damit falsche Server schnell auffallen.
    let addr = format!("{}:{}", p.host.trim(), p.port);
    // Nach einem Netzwechsel (WLAN zu Mobilfunk) scheitert die Namensauflösung manchmal kurz: einmal nachfassen.
    let lookup = || std::net::ToSocketAddrs::to_socket_addrs(&addr).map(|a| a.collect::<Vec<_>>());
    let addrs = match lookup() {
        Ok(a) if !a.is_empty() => a,
        _ => {
            std::thread::sleep(std::time::Duration::from_millis(1500));
            lookup().ok().filter(|a| !a.is_empty()).ok_or_else(|| {
                Mail42Error::Connection(format!(
                    "{} ist gerade nicht erreichbar. Hat das Gerät Netz? Mail42 versucht es beim nächsten Abgleich wieder.",
                    p.host.trim()
                ))
            })?
        }
    };
    // Alle Adressen probieren, IPv4 zuerst: manche Netze melden IPv6, leiten es aber nicht weiter.
    // Die erste Verbindung, die steht, wird gleich benutzt (früher wurde danach ein zweites Mal verbunden).
    let mut addrs = addrs;
    addrs.sort_by_key(|a| a.is_ipv6());
    let mut last = None;
    let mut tcp = None;
    for sock in addrs.iter().take(4) {
        match TcpStream::connect_timeout(sock, CONNECT_TIMEOUT) {
            Ok(t) => {
                tcp = Some(t);
                break;
            }
            Err(e) => last = Some(e),
        }
    }
    let Some(tcp) = tcp else {
        return Err(Mail42Error::Connection(format!(
            "{addr} antwortet nicht ({})",
            last.map(|e| e.to_string()).unwrap_or_default()
        )));
    };
    // Ohne Zeitgrenze konnte eine tote Verbindung (Funkloch, Netzwechsel) ewig hängen.
    let io = |e: std::io::Error| Mail42Error::Connection(e.to_string());
    tcp.set_read_timeout(Some(READ_TIMEOUT)).map_err(io)?;
    tcp.set_write_timeout(Some(READ_TIMEOUT)).map_err(io)?;
    let _ = tcp.set_nodelay(true);
    let socket = tcp.try_clone().map_err(io)?;
    let tls = |tcp: TcpStream| -> Result<imap::Connection> {
        let connector = native_tls::TlsConnector::new().map_err(|e| Mail42Error::Connection(e.to_string()))?;
        let stream = connector
            .connect(p.host.trim(), tcp)
            .map_err(|e| Mail42Error::Connection(e.to_string()))?;
        Ok(Box::new(stream))
    };
    let mut client = match p.security {
        Security::None => {
            let mut c = imap::Client::new(Box::new(tcp) as imap::Connection);
            c.read_greeting().map_err(conn_err)?;
            c
        }
        Security::Tls => {
            let mut c = imap::Client::new(tls(tcp)?);
            c.read_greeting().map_err(conn_err)?;
            c
        }
        Security::StartTls => {
            starttls(&tcp)?;
            let mut c = imap::Client::new(tls(tcp)?);
            c.greeting_read = true;
            c
        }
    };
    let _ = &mut client;
    let session = match p.credential {
        Credential::Password(password) => client
            .login(p.username, password)
            .map_err(|(e, _)| Mail42Error::Authentication(password_hint(p.host, &e.to_string()))),
        Credential::Bearer(token) => client
            .authenticate(
                "XOAUTH2",
                &crate::oauth::XOAuth2 {
                    user: p.username.to_string(),
                    token: token.clone(),
                },
            )
            .map_err(|(e, _)| {
                Mail42Error::Authentication(format!(
                    "Der Mailserver nimmt die Anmeldung nicht an. Ist der Zugriff per IMAP für das Postfach erlaubt? ({e})"
                ))
            }),
    }?;
    Ok((session, socket))
}

/// STARTTLS von Hand: Begrüßung lesen, auf Verschlüsselung umschalten. Danach spricht der Server erst wieder,
/// wenn die Verschlüsselung steht, darum liest das hier nie zu weit.
fn starttls(tcp: &TcpStream) -> Result<()> {
    use std::io::{BufRead, BufReader, Write};
    let io = |e: std::io::Error| Mail42Error::Connection(e.to_string());
    let mut reader = BufReader::new(tcp.try_clone().map_err(io)?);
    let mut line = String::new();
    reader.read_line(&mut line).map_err(io)?;
    (&*tcp).write_all(b"m42 STARTTLS\r\n").map_err(io)?;
    loop {
        line.clear();
        if reader.read_line(&mut line).map_err(io)? == 0 {
            return Err(Mail42Error::Connection("Server hat die Verbindung beendet (STARTTLS)".into()));
        }
        if let Some(rest) = line.strip_prefix("m42 ") {
            return if rest.to_ascii_uppercase().starts_with("OK") {
                Ok(())
            } else {
                Err(Mail42Error::Connection(format!("Der Server kann kein STARTTLS: {}", rest.trim())))
            };
        }
    }
}

/// Frisch verbinden und anmelden (ohne die offen gehaltenen Verbindungen).
fn connect_fresh(store: &Mutex<Store>, account: &AccountRow) -> Result<(Session<Conn>, TcpStream)> {
    let scope = store.lock().unwrap().scope();
    let attempt = || {
        let credential =
            crate::oauth::credential(store, &scope, account.id, &crate::oauth::endpoints)
                .map_err(|e| (e, false))?;
        connect_with_socket(&ConnectParams {
            host: &account.imap_host,
            port: account.imap_port,
            security: account.imap_security,
            username: &account.username,
            credential: &credential,
        })
        .map_err(|e| (e, matches!(credential, Credential::Bearer(_))))
    };
    match attempt() {
        Ok(session) => Ok(session),
        // Ein kurzlebiger Schlüssel kann vorzeitig ungültig werden: einmal frisch holen.
        Err((Mail42Error::Authentication(_), true)) => {
            crate::oauth::forget(&scope, account.id);
            attempt().map_err(|(e, _)| e)
        }
        Err((e, _)) => Err(e),
    }
}

// ---------- Offen gehaltene Verbindungen (Tempo, Kai 14.12.2026) ----------
//
// Früher baute jeder Abgleich und jede ältere Mail eine neue Verbindung auf: Verbinden, Verschlüsseln,
// Anmelden, Ordner wählen. Mit Handynetz sind das sechs bis acht Wege hin und zurück, bevor die erste Mail
// kommt. Jetzt bleibt je Konto eine angemeldete Verbindung ein paar Minuten offen und wird wiederverwendet,
// so wie Outlook und Thunderbird es machen.

/// So lange bleibt eine unbenutzte Verbindung offen. Danach (oder nach einem Netzwechsel) wird neu verbunden.
const KEEP_OPEN: Duration = Duration::from_secs(5 * 60);
/// So frisch benutzt, gilt eine Verbindung ohne Nachfrage als lebendig (spart einen Weg übers Netz). Geht es
/// doch schief, versuchen die Aufrufer es einmal mit einer neuen Verbindung.
const FRESH: Duration = Duration::from_secs(20);
/// Vor der Wiederverwendung ein kurzes NOOP: Antwortet der Server darauf nicht so schnell, ist die Leitung tot.
const PROBE_TIMEOUT: Duration = Duration::from_secs(4);

struct Parked {
    session: Session<Conn>,
    socket: TcpStream,
    since: Instant,
}

fn parked() -> std::sync::MutexGuard<'static, HashMap<(String, i64), Parked>> {
    static PARKED: std::sync::OnceLock<Mutex<HashMap<(String, i64), Parked>>> = std::sync::OnceLock::new();
    PARKED.get_or_init(Default::default).lock().unwrap_or_else(|p| p.into_inner())
}

/// Alle offen gehaltenen Verbindungen schließen (Netzwechsel, Konto geändert oder entfernt).
pub(crate) fn forget_connections() {
    let all: Vec<Parked> = parked().drain().map(|(_, p)| p).collect();
    // Nicht höflich abmelden: Nach einem Netzwechsel würde das nur warten.
    drop(all);
}

/// Eine angemeldete Verbindung zu einem Konto. Mit [`Lease::keep`] geht sie danach zurück in den Vorrat,
/// sonst wird sie geschlossen.
pub(crate) struct Lease {
    session: Option<Session<Conn>>,
    socket: TcpStream,
    key: (String, i64),
    keep: bool,
}

impl Lease {
    /// Hat alles geklappt: Verbindung für den nächsten Abgleich offen halten.
    pub(crate) fn keep(mut self) {
        self.keep = true;
    }

    /// Nach getaner Arbeit: Hat alles geklappt, bleibt die Verbindung offen; nach einem Fehler wird sie
    /// geschlossen (ohne Abmelden, das könnte auf einer toten Leitung lange warten).
    pub(crate) fn finish<T>(self, result: &Result<T>) {
        if result.is_ok() {
            self.keep();
        }
    }

    /// Sauber abmelden statt offen halten (z. B. nach IDLE ohne Neuigkeit).
    pub(crate) fn logout(mut self) {
        if let Some(mut s) = self.session.take() {
            let _ = s.logout();
        }
    }
}

impl std::ops::Deref for Lease {
    type Target = Session<Conn>;
    fn deref(&self) -> &Session<Conn> {
        self.session.as_ref().expect("Verbindung")
    }
}

impl std::ops::DerefMut for Lease {
    fn deref_mut(&mut self) -> &mut Session<Conn> {
        self.session.as_mut().expect("Verbindung")
    }
}

impl Drop for Lease {
    fn drop(&mut self) {
        let Some(session) = self.session.take() else { return };
        if !self.keep {
            return; // schließt die Leitung
        }
        let _ = self.socket.set_read_timeout(Some(READ_TIMEOUT));
        let Ok(socket) = self.socket.try_clone() else { return };
        parked().insert(self.key.clone(), Parked { session, socket, since: Instant::now() });
    }
}

/// Verbindung zu einem Konto: eine offen gehaltene, wenn sie noch lebt, sonst eine neue.
pub(crate) fn connect_account(store: &Mutex<Store>, account: &AccountRow) -> Result<Lease> {
    let key = (store.lock().unwrap().scope(), account.id);
    let waiting = parked().remove(&key);
    if let Some(mut p) = waiting {
        if p.since.elapsed() < FRESH {
            return Ok(Lease { session: Some(p.session), socket: p.socket, key, keep: false });
        }
        if p.since.elapsed() < KEEP_OPEN {
            let _ = p.socket.set_read_timeout(Some(PROBE_TIMEOUT));
            if p.session.noop().is_ok() {
                let _ = p.socket.set_read_timeout(Some(READ_TIMEOUT));
                return Ok(Lease { session: Some(p.session), socket: p.socket, key, keep: false });
            }
        }
    }
    let (mut session, socket) = connect_fresh(store, account)?;
    // Einmal je Verbindung (gilt, solange sie offen ist).
    enable_condstore(&mut session);
    Ok(Lease { session: Some(session), socket, key, keep: false })
}

fn conn_err(e: imap::Error) -> Mail42Error {
    Mail42Error::Connection(e.to_string())
}

/// Push statt Abholen: wartet per IMAP IDLE, bis der Server im Posteingang eine Änderung meldet
/// (`Ok(true)`), höchstens `max` lang oder bis `stop` gesetzt wird (`Ok(false)`). Gewartet wird in kurzen
/// Abschnitten, damit das Aufhören schnell geht; die Verbindung bleibt dabei offen und kostet kaum Akku.
/// Kann der Server kein IDLE, kommt `Unsupported` zurück, und die App fragt in Abständen selbst nach.
pub(crate) fn wait_for_inbox(
    store: &Mutex<Store>,
    account: &AccountRow,
    max: std::time::Duration,
    slice: std::time::Duration,
    stop: &std::sync::atomic::AtomicBool,
) -> Result<bool> {
    use std::sync::atomic::Ordering;
    let inbox = store
        .lock()
        .unwrap()
        .folders(account.id)?
        .into_iter()
        .find(|f| f.role == FolderRole::Inbox)
        .map(|f| f.path)
        .unwrap_or_else(|| "INBOX".into());
    let mut session = connect_account(store, account)?;
    let caps = session.capabilities().map_err(conn_err)?;
    if !caps.has_str("IDLE") {
        session.logout();
        return Err(Mail42Error::InvalidInput(
            "Der Server kann kein IDLE".into(),
        ));
    }
    session.examine(&inbox).map_err(conn_err)?;
    let started = std::time::Instant::now();
    let mut changed = false;
    while !stop.load(Ordering::Relaxed) && started.elapsed() < max {
        let outcome = session
            .idle()
            .timeout(slice)
            .keepalive(false)
            .wait_while(imap::extensions::idle::stop_on_any);
        match outcome {
            Ok(imap::extensions::idle::WaitOutcome::MailboxChanged) => {
                changed = true;
                break;
            }
            Ok(imap::extensions::idle::WaitOutcome::TimedOut) => {}
            Err(e) => {
                // Leitung vermutlich tot: schließen, nicht abmelden.
                drop(session);
                return Err(conn_err(e));
            }
        }
    }
    // Die angemeldete Verbindung gleich für den folgenden Abgleich offen halten.
    session.keep();
    Ok(changed)
}

/// Nur den Posteingang eines Kontos abgleichen (plus ausstehende Änderungen hochschicken). Das ist der
/// schnelle erste Schritt beim Öffnen; die übrigen Ordner folgen danach leise mit [`sync_account`].
/// Kennt Mail42 die Ordner des Kontos noch nicht, wird gleich alles abgeglichen.
pub(crate) fn sync_inbox(store: &Mutex<Store>, account: &AccountRow) -> Result<u32> {
    let inbox = store
        .lock()
        .unwrap()
        .folders(account.id)?
        .into_iter()
        .find(|f| f.role == FolderRole::Inbox);
    let Some(inbox) = inbox else {
        return sync_account(store, account);
    };
    let mut session = connect_account(store, account)?;
    let result = (|| {
        push_pending_flags(store, account, &mut session)?;
        push_pending_moves(store, account, &mut session, UNDO_SECONDS)?;
        sync_folder(
            store,
            account,
            &mut session,
            inbox.id,
            &inbox.path,
            FolderRole::Inbox,
        )
    })();
    session.finish(&result);
    match result {
        // Die Anmeldung hat geklappt, nur ein Schritt danach nicht (z. B. Posteingang umbenannt, Verschieben
        // abgelehnt, Verbindung mittendrin weg). Dann nicht „Server nicht erreichbar“ melden, sondern einmal
        // den vollen Abgleich versuchen (Kai 15.12.2026: Hinweis stand da, obwohl Mails kamen).
        Err(Mail42Error::Connection(_)) => sync_account(store, account),
        other => other,
    }
}

/// Gleicht ein Konto ab und liefert die Zahl neuer Mails.
pub(crate) fn sync_account(store: &Mutex<Store>, account: &AccountRow) -> Result<u32> {
    let mut session = connect_account(store, account)?;
    let result = sync_with_session(store, account, &mut session);
    session.finish(&result);
    if result.is_ok() {
        store
            .lock()
            .unwrap()
            .set_last_sync(account.id, chrono::Utc::now().timestamp())?;
    }
    result
}

/// CONDSTORE einschalten, wo der Server es kann: dann meldet jeder Ordner beim Öffnen seinen
/// HIGHESTMODSEQ, und unveränderte Ordner lassen sich ganz überspringen.
fn enable_condstore(session: &mut Session<Conn>) {
    let can = session
        .capabilities()
        .map(|c| c.has_str("CONDSTORE") && c.has_str("ENABLE"))
        .unwrap_or(false);
    if can {
        let _ = session.run_command_and_check_ok("ENABLE CONDSTORE");
    }
}

fn sync_with_session(
    store: &Mutex<Store>,
    account: &AccountRow,
    session: &mut Session<Conn>,
) -> Result<u32> {
    push_pending_flags(store, account, session)?;
    push_pending_moves(store, account, session, UNDO_SECONDS)?;

    // 1. Ordner
    let names = session.list(Some(""), Some("*")).map_err(conn_err)?;
    let mut listed: Vec<(String, String, Vec<String>)> = vec![];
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
        let delim = name.delimiter().unwrap_or("/").to_string();
        listed.push((name.name().to_string(), delim, attrs));
    }
    let mut folders: Vec<(i64, String, FolderRole)> = vec![];
    for (path, delim, role, display) in assign_roles(&listed) {
        let depth = if role == FolderRole::Other {
            path.matches(delim.as_str()).count() as u32
        } else {
            0
        };
        let id = store
            .lock()
            .unwrap()
            .upsert_folder(account.id, &path, &display, role, depth, &delim)?;
        folders.push((id, path, role));
    }
    folders.sort_by_key(|f| f.2.order());

    // 2. Mails pro Ordner
    let mut new_total = 0;
    for (folder_id, path, role) in folders {
        new_total += sync_folder(store, account, session, folder_id, &path, role)?;
    }
    Ok(new_total)
}

/// Einen Ordner abgleichen: Gelöschtes entfernen, Status auffrischen, Neues holen.
fn sync_folder(
    store: &Mutex<Store>,
    account: &AccountRow,
    session: &mut Session<Conn>,
    folder_id: i64,
    path: &str,
    role: FolderRole,
) -> Result<u32> {
    let mut new_total = 0;
    let mailbox = match session.examine(path) {
        Ok(m) => m,
        Err(_) => return Ok(0), // Ordner kann zwischenzeitlich gelöscht worden sein.
    };
    {
        let s = store.lock().unwrap();
        s.reset_folder_if_uidvalidity_changed(folder_id, mailbox.uid_validity.unwrap_or(0))?;
    }
    // Hat sich am Ordner seit dem letzten Mal nichts getan, ist hier Schluss. Das spart bei jedem
    // Abgleich das Durchsehen von Tausenden Mails je Ordner.
    let state_key = format!("imap_state:{folder_id}");
    let now = chrono::Utc::now().timestamp();
    let local_count = store.lock().unwrap().known_uids(folder_id)?.len();
    let signature = folder_signature(&mailbox, local_count);
    let saved = store
        .lock()
        .unwrap()
        .setting(&state_key)
        .unwrap_or_default();
    if let Some(sig) = &signature {
        if unchanged(&saved, sig, mailbox.highest_mod_seq.is_some(), now) {
            return Ok(0);
        }
    }
    // Kann der Server CONDSTORE und kennen wir den letzten Stand, reicht es, nur die seither geänderten
    // Markierungen zu holen statt die aller bekannten Mails (Tempo, Kai 14.12.2026).
    let changed_since = previous_modseq(&saved, mailbox.uid_validity.unwrap_or(0))
        .filter(|_| mailbox.highest_mod_seq.is_some());
    let server_uids: BTreeSet<u32> = if mailbox.exists == 0 {
        BTreeSet::new()
    } else {
        session
            .uid_search("ALL")
            .map_err(conn_err)?
            .into_iter()
            .collect()
    };
    // Die neuesten Mails, dazu immer alles Ungelesene und Markierte, egal wie alt.
    let mut keep: Vec<u32> = server_uids
        .iter()
        .rev()
        .take(keep_count(role))
        .copied()
        .collect();
    if server_uids.len() > keep.len() {
        let mut extra: BTreeSet<u32> = BTreeSet::new();
        // Eine Frage statt zwei: ein Weg weniger übers Netz.
        if let Ok(found) = session.uid_search("OR UNSEEN FLAGGED") {
            extra.extend(found);
        }
        let have: HashSet<u32> = keep.iter().copied().collect();
        keep.extend(extra.into_iter().rev().filter(|u| !have.contains(u)));
        keep.sort_unstable_by(|a, b| b.cmp(a));
    }
    let full_set: HashSet<u32> = server_uids
        .iter()
        .rev()
        .take(full_count(role))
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
    // Mit CONDSTORE nur, was sich seit dem letzten Mal geändert hat (eine Anfrage, meist fast leer).
    // Ohne: in großen Stücken, damit es wenige Wege übers Netz sind (früher 500er Stücke, also zehn Wege).
    // Kai, 16.12.2026: Die Liste aller bekannten UIDs wurde bei verstreuten Nummern länger als die
    // 20 KB, die manche Server je Befehl erlauben („Command line too long“), und der Posteingang kam nie
    // mehr durch. Mit CONDSTORE reicht „1:*“ (der Server schickt ohnehin nur Geändertes), sonst werden
    // die Listen nach Länge in Stücke geteilt.
    let flag_requests: Vec<(String, String)> = match changed_since {
        Some(modseq) if !known_keep.is_empty() => {
            vec![("1:*".to_string(), format!("(UID FLAGS) (CHANGEDSINCE {modseq})"))]
        }
        _ => uid_sets(&known_keep, MAX_SET_BYTES)
            .into_iter()
            .map(|set| (set, "(UID FLAGS)".to_string()))
            .collect(),
    };
    for (set, query) in flag_requests {
        let fetches = session.uid_fetch(set, query).map_err(conn_err)?;
        let s = store.lock().unwrap();
        let tx = s.conn.unchecked_transaction()?;
        for f in fetches.iter() {
            let Some(uid) = f.uid else { continue };
            if let Some(id) = known.get(&uid) {
                let fl = Flags::from(f.flags());
                s.update_flags(*id, fl.seen, fl.flagged, fl.answered, &fl.keywords)?;
            }
        }
        tx.commit()?;
    }

    // Neue Mails holen (neueste zuerst). Zerlegt wird außerhalb der Datenbanksperre, gespeichert
    // in einem Rutsch, damit die Liste beim Durchklicken nie auf den Abgleich warten muss.
    let new_uids: Vec<u32> = keep
        .iter()
        .filter(|u| !known.contains_key(u))
        .copied()
        .collect();
    let (recent, older): (Vec<u32>, Vec<u32>) =
        new_uids.into_iter().partition(|u| full_set.contains(u));
    for chunk in recent.chunks(40) {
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
            let parsed: Vec<(u32, Flags, mime::Parsed, &[u8])> = fetches
                .iter()
                .filter_map(|f| {
                    let (uid, body) = (f.uid?, f.body()?);
                    let date = f.internal_date().map(|d| d.timestamp()).unwrap_or(0);
                    Some((
                        uid,
                        Flags::from(f.flags()),
                        mime::summarize(body, date),
                        body,
                    ))
                })
                .collect();
            new_total += save_new(store, account, folder_id, &parsed, true)?;
        }
        if !large.is_empty() {
            new_total += fetch_headers(store, account, session, folder_id, &large, true)?;
        }
    }
    for chunk in older.chunks(200) {
        new_total += fetch_headers(store, account, session, folder_id, chunk, false)?;
    }
    if signature.is_some() {
        let s = store.lock().unwrap();
        let local_count = s.known_uids(folder_id)?.len();
        if let Some(sig) = folder_signature(&mailbox, local_count) {
            s.set_setting(&state_key, &format!("{sig}|{now}"))?;
        }
    }
    Ok(new_total)
}

/// Fingerabdruck eines Ordners: ändert sich, sobald eine Mail dazukommt oder verschwindet (UIDNEXT,
/// EXISTS), und mit CONDSTORE auch, sobald sich nur ein Lese- oder Markierungsstatus ändert
/// (HIGHESTMODSEQ). Ohne UIDNEXT vom Server gibt es keinen, dann wird immer abgeglichen.
fn folder_signature(mailbox: &imap::types::Mailbox, local_count: usize) -> Option<String> {
    let next = mailbox.uid_next?;
    Some(format!(
        "{}:{}:{}:{}:{}",
        mailbox.uid_validity.unwrap_or(0),
        next,
        mailbox.exists,
        mailbox.highest_mod_seq.unwrap_or(0),
        local_count
    ))
}

/// Ohne HIGHESTMODSEQ sieht man geänderte Lese-Markierungen nicht am Fingerabdruck: dann trotzdem
/// spätestens alle 10 Minuten den Status auffrischen.
/// HIGHESTMODSEQ aus dem gespeicherten Fingerabdruck, wenn er zur selben UIDVALIDITY gehört.
fn previous_modseq(saved: &str, uid_validity: u32) -> Option<u64> {
    let sig = saved.split('|').next()?;
    let parts: Vec<&str> = sig.split(':').collect();
    if parts.len() < 4 || parts[0] != uid_validity.to_string() {
        return None;
    }
    parts[3].parse().ok().filter(|m: &u64| *m > 0)
}

fn unchanged(saved: &str, signature: &str, has_modseq: bool, now: i64) -> bool {
    let Some((sig, at)) = saved.split_once('|') else {
        return false;
    };
    let at: i64 = at.parse().unwrap_or(0);
    sig == signature && (has_modseq || now - at < 600)
}

/// Höchstlänge einer UID-Liste in einem Befehl. Server begrenzen die ganze Befehlszeile oft auf
/// rund 20 KB (Dovecot, Strato); mit Abstand darunter bleiben.
const MAX_SET_BYTES: usize = 8000;

/// UIDs als kompakte Listen („1:5,9,12:20“), keine länger als `max_bytes`.
fn uid_sets(uids: &[u32], max_bytes: usize) -> Vec<String> {
    let all = uid_set(uids);
    let mut out = vec![];
    let mut current = String::new();
    for part in all.split(',').filter(|p| !p.is_empty()) {
        if !current.is_empty() && current.len() + 1 + part.len() > max_bytes {
            out.push(std::mem::take(&mut current));
        }
        if !current.is_empty() {
            current.push(',');
        }
        current.push_str(part);
    }
    if !current.is_empty() {
        out.push(current);
    }
    out
}

/// Nur den Kopf holen: der Inhalt wird beim Öffnen vom Server nachgeladen.
/// `large`: die Mail ist zu groß zum Vorladen (dann hat sie sehr wahrscheinlich Anhänge).
fn fetch_headers(
    store: &Mutex<Store>,
    account: &AccountRow,
    session: &mut Session<Conn>,
    folder_id: i64,
    uids: &[u32],
    large: bool,
) -> Result<u32> {
    let fetches = session
        .uid_fetch(uid_set(uids), "(UID FLAGS INTERNALDATE BODY.PEEK[HEADER])")
        .map_err(conn_err)?;
    let parsed: Vec<(u32, Flags, mime::Parsed, &[u8])> = fetches
        .iter()
        .filter_map(|f| {
            let (uid, header) = (f.uid?, f.header()?);
            let date = f.internal_date().map(|d| d.timestamp()).unwrap_or(0);
            let mut p = mime::summarize(header, date);
            if large {
                p.has_attachments = true;
            }
            Some((uid, Flags::from(f.flags()), p, header))
        })
        .collect();
    save_new(store, account, folder_id, &parsed, false)
}

/// Neue Mails in einem Rutsch speichern.
fn save_new(
    store: &Mutex<Store>,
    account: &AccountRow,
    folder_id: i64,
    mails: &[(u32, Flags, mime::Parsed, &[u8])],
    with_body: bool,
) -> Result<u32> {
    if mails.is_empty() {
        return Ok(0);
    }
    let s = store.lock().unwrap();
    let tx = s.conn.unchecked_transaction()?;
    for (uid, fl, parsed, raw) in mails {
        s.insert_message(
            account.id,
            folder_id,
            &NewMessage {
                uid: *uid,
                parsed,
                seen: fl.seen,
                flagged: fl.flagged,
                answered: fl.answered,
                keywords: &fl.keywords,
                raw: with_body.then_some(*raw),
            },
        )?;
    }
    tx.commit()?;
    Ok(mails.len() as u32)
}

/// Nur lokale Änderungen hochladen, ohne neue Mails zu holen. Ordner, in die
/// etwas verschoben wurde, werden gleich mit abgeglichen, damit die Mail dort
/// mit ihrer echten Server-Nummer erscheint.
pub(crate) fn push_only(store: &Mutex<Store>, account: &AccountRow, grace: i64) -> Result<()> {
    let mut session = connect_account(store, account)?;
    let r = push_pending_flags(store, account, &mut session).and_then(|_| {
        let touched = push_pending_moves(store, account, &mut session, grace)?;
        let folders = store.lock().unwrap().folders(account.id)?;
        for f in folders.iter().filter(|f| touched.contains(&f.id)) {
            sync_folder(store, account, &mut session, f.id, &f.path, f.role)?;
        }
        Ok(())
    });
    session.finish(&r);
    r
}

/// Nach dem Senden: Kopie in „Gesendet“ ablegen und die Ursprungsmail als beantwortet
/// bzw. weitergeleitet kennzeichnen. `original` = (Ordnerpfad, UID, weitergeleitet).
pub(crate) fn file_sent(
    store: &Mutex<Store>,
    account: &AccountRow,
    message: &[u8],
    original: Option<(String, u32, bool)>,
    sync_sent: bool,
) -> Result<()> {
    let mut session = connect_account(store, account)?;
    let r = (|| {
        let folders = store.lock().unwrap().folders(account.id)?;
        let sent = folders.iter().find(|f| f.role == FolderRole::Sent);
        // Gmail legt die Kopie selbst ab, sonst läge sie doppelt da.
        let host = account.smtp_host.to_lowercase();
        let saves_itself = host.ends_with("gmail.com") || host.ends_with("googlemail.com");
        if !saves_itself {
            let path = sent
                .map(|f| f.path.clone())
                .unwrap_or_else(|| "Sent".into());
            if sent.is_none() {
                let _ = session.create(&path);
                let _ = session.subscribe(&path);
            }
            session
                .append(&path, message)
                .flag(imap::types::Flag::Seen)
                .finish()
                .map_err(conn_err)?;
        }
        if let Some((path, uid, forwarded)) = original {
            if uid > 0 && session.select(&path).is_ok() {
                let flag = if forwarded {
                    "+FLAGS.SILENT ($Forwarded)"
                } else {
                    "+FLAGS.SILENT (\\Answered)"
                };
                // Manche Server kennen $Forwarded nicht; das ist kein Grund für eine Fehlermeldung.
                let _ = session.uid_store(uid.to_string(), flag);
            }
        }
        if sync_sent {
            if let Some(f) = sent {
                sync_folder(store, account, &mut session, f.id, &f.path, f.role)?;
            }
        }
        Ok(())
    })();
    session.finish(&r);
    r
}

/// Legt einen Entwurf im Ordner „Entwürfe“ ab, entfernt dort die vorige Fassung (`old_uid`)
/// und gleicht den Ordner ab. Liefert den Ordner.
pub(crate) fn store_draft(
    store: &Mutex<Store>,
    account: &AccountRow,
    message: &[u8],
    old_uid: Option<u32>,
) -> Result<i64> {
    let drafts = store
        .lock()
        .unwrap()
        .folders(account.id)?
        .into_iter()
        .find(|f| f.role == FolderRole::Drafts)
        .ok_or_else(|| {
            Mail42Error::NotFound(
                "Dieses Konto hat keinen Ordner für Entwürfe. Lege auf dem Server einen Ordner „Entwürfe“ an und gleiche neu ab.".into(),
            )
        })?;
    let mut session = connect_account(store, account)?;
    let r = (|| {
        session
            .append(&drafts.path, message)
            .flag(imap::types::Flag::Draft)
            .flag(imap::types::Flag::Seen)
            .finish()
            .map_err(conn_err)?;
        if let Some(uid) = old_uid.filter(|u| *u > 0) {
            expunge_uid(&mut session, &drafts.path, uid);
        }
        sync_folder(
            store,
            account,
            &mut session,
            drafts.id,
            &drafts.path,
            drafts.role,
        )?;
        Ok(drafts.id)
    })();
    session.finish(&r);
    r
}

/// Entfernt einen Entwurf endgültig vom Server (nach dem Senden).
pub(crate) fn remove_draft(
    store: &Mutex<Store>,
    account: &AccountRow,
    path: &str,
    uid: u32,
) -> Result<()> {
    let mut session = connect_account(store, account)?;
    expunge_uid(&mut session, path, uid);
    session.keep();
    Ok(())
}

/// Eine einzelne Nachricht endgültig löschen. Fehler sind hier nur ärgerlich, nicht schlimm.
fn expunge_uid(session: &mut Session<Conn>, path: &str, uid: u32) {
    if session.select(path).is_err() {
        return;
    }
    let set = uid.to_string();
    if session.uid_store(&set, "+FLAGS.SILENT (\\Deleted)").is_ok()
        && session.uid_expunge(&set).is_err()
    {
        let _ = session.expunge();
    }
}

/// Wie lange eine Verschiebung nur lokal bleibt, damit „Rückgängig“ sicher funktioniert.
pub(crate) const UNDO_SECONDS: i64 = 7;

/// Lokal verschobene oder gelöschte Mails auf dem Server nachziehen.
/// Liefert die Ordner, in denen dadurch etwas Neues liegt.
fn push_pending_moves(
    store: &Mutex<Store>,
    account: &AccountRow,
    session: &mut Session<Conn>,
    grace: i64,
) -> Result<HashSet<i64>> {
    let before = chrono::Utc::now().timestamp() - grace;
    let pending = store.lock().unwrap().pending_moves(account.id, before)?;
    let mut touched = HashSet::new();
    if pending.is_empty() {
        return Ok(touched);
    }
    let caps = session.capabilities().map_err(conn_err)?;
    let can_move = caps.has_str("MOVE");
    let uidplus = caps.has_str("UIDPLUS");
    drop(caps);

    // Gruppenweise: gleicher Quell- und Zielordner in einem Befehl.
    let mut i = 0;
    while i < pending.len() {
        let first = &pending[i];
        let mut j = i;
        while j < pending.len()
            && pending[j].source_path == first.source_path
            && pending[j].target_path == first.target_path
        {
            j += 1;
        }
        let group = &pending[i..j];
        i = j;
        let uids: Vec<u32> = group.iter().map(|m| m.uid).filter(|u| *u > 0).collect();
        let ids: Vec<i64> = group.iter().map(|m| m.id).collect();
        // Ob der Server Nein gesagt hat (dann lokal zurücknehmen) oder nur die Leitung
        // weg ist (dann bleibt alles vorgemerkt und geht beim nächsten Abgleich raus).
        let refused = |e: &imap::Error| matches!(e, imap::Error::No(_) | imap::Error::Bad(_));
        let source_gone = match session.select(&first.source_path) {
            Ok(_) => false,
            Err(e) if refused(&e) => true,
            Err(e) => return Err(conn_err(e)),
        };
        if uids.is_empty() || source_gone {
            // Quelle gibt es nicht mehr: lokal aufräumen, der nächste Abgleich zeigt den wahren Stand.
            store.lock().unwrap().delete_messages(&ids)?;
            continue;
        }
        let set = uid_set(&uids);
        let delete_from_source = |session: &mut Session<Conn>| -> imap::Result<()> {
            session.uid_store(&set, "+FLAGS.SILENT (\\Deleted)")?;
            if uidplus {
                session.uid_expunge(&set)?;
            } else {
                session.expunge()?;
            }
            Ok(())
        };
        let done = match &first.target_path {
            None => delete_from_source(session),
            Some(target) => {
                let transfer = |session: &mut Session<Conn>| -> imap::Result<()> {
                    if can_move {
                        session.uid_mv(&set, target)
                    } else {
                        session.uid_copy(&set, target)?;
                        delete_from_source(session)
                    }
                };
                match transfer(session) {
                    Err(e) if refused(&e) => {
                        // Zielordner fehlt vielleicht noch (z. B. Archiv): anlegen und noch einmal.
                        let _ = session.create(target);
                        let _ = session.subscribe(target);
                        session
                            .select(&first.source_path)
                            .and_then(|_| transfer(session))
                    }
                    other => other,
                }
            }
        };
        match done {
            Ok(()) => {
                // Die Platzhalter weichen den echten Mails, die der Abgleich des Zielordners holt.
                store.lock().unwrap().delete_messages(&ids)?;
                if first.target_path.is_some() {
                    touched.insert(first.target_folder);
                }
            }
            Err(e) if refused(&e) => {
                // Nichts verlieren: Mails wieder dorthin legen, wo sie auf dem Server sind.
                let s = store.lock().unwrap();
                for id in &ids {
                    s.undo_move(*id)?;
                }
                return Err(Mail42Error::Connection(format!(
                    "Der Server hat das Verschieben abgelehnt, die Mails liegen wieder am alten Platz. ({e})"
                )));
            }
            Err(e) => return Err(conn_err(e)),
        }
    }
    Ok(touched)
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
    // Kategorien und Bearbeitungsstand. Lehnt der Server eigene Schlüsselwörter ab, bleibt es
    // beim lokalen Stand bis zum nächsten Abgleich; hängen bleibt nichts.
    let pending = store.lock().unwrap().pending_keywords(account.id)?;
    for (id, path, uid, keyword, put) in pending {
        if current.as_deref() != Some(path.as_str()) {
            if session.select(&path).is_err() {
                continue;
            }
            current = Some(path.clone());
        }
        let command = format!("{}FLAGS.SILENT ({keyword})", if put { '+' } else { '-' });
        match session.uid_store(uid.to_string(), command) {
            Ok(_) | Err(imap::Error::No(_)) | Err(imap::Error::Bad(_)) => {
                store.lock().unwrap().clear_pending_keyword(id, &keyword)?;
            }
            Err(e) => return Err(conn_err(e)),
        }
    }
    Ok(())
}

/// Volltextsuche auf dem Server (Kai, 12.12.2026) für Mails, deren Text Mail42 nicht gespeichert hat:
/// sucht in den Ordnern `folders` (id, Pfad) nach allen `words` (IMAP TEXT), lädt bis zu `max` Treffer,
/// die lokal nur als Kopf da sind, vollständig nach und legt den Text ab. Liefert die Zahl der geladenen Mails.
pub(crate) fn server_search(
    store: &Mutex<Store>,
    account: &AccountRow,
    folders: &[(i64, String)],
    words: &[String],
    max: usize,
) -> Result<u32> {
    if words.is_empty() || folders.is_empty() {
        return Ok(0);
    }
    let query = {
        let parts: Vec<String> = words
            .iter()
            .map(|w| format!("TEXT \"{}\"", w.replace(['"', '\\'], "")))
            .collect();
        let ascii = words.iter().all(|w| w.is_ascii());
        if ascii { parts.join(" ") } else { format!("CHARSET UTF-8 {}", parts.join(" ")) }
    };
    let mut session = connect_account(store, account)?;
    let mut loaded = 0u32;
    for (folder_id, path) in folders {
        if loaded as usize >= max {
            break;
        }
        if session.examine(path).is_err() {
            continue;
        }
        let Ok(found) = session.uid_search(&query) else { continue };
        if found.is_empty() {
            continue;
        }
        // Nur, was lokal da ist, aber ohne Text; neueste (höchste UID) zuerst.
        let missing: Vec<(i64, u32)> = {
            let s = store.lock().map_err(|_| Mail42Error::Storage("Speicher gesperrt".into()))?;
            let mut hits: Vec<u32> = found.into_iter().collect();
            hits.sort_unstable_by(|a, b| b.cmp(a));
            let mut out = vec![];
            for uid in hits {
                if out.len() + loaded as usize >= max {
                    break;
                }
                let row: Option<(i64, i64)> = s
                    .conn
                    .query_row(
                        "SELECT m.id, (SELECT COUNT(*) FROM bodies b WHERE b.message_id=m.id) FROM messages m
                         WHERE m.folder_id=?1 AND m.uid=?2 AND m.expunge=0",
                        rusqlite::params![folder_id, uid],
                        |r| Ok((r.get(0)?, r.get(1)?)),
                    )
                    .optional()
                    .ok()
                    .flatten();
                if let Some((id, 0)) = row {
                    out.push((id, uid));
                }
            }
            out
        };
        if missing.is_empty() {
            continue;
        }
        let uids: Vec<u32> = missing.iter().map(|(_, u)| *u).collect();
        let Ok(fetches) = session.uid_fetch(uid_set(&uids), "(UID BODY.PEEK[])") else { continue };
        let s = store.lock().map_err(|_| Mail42Error::Storage("Speicher gesperrt".into()))?;
        for f in fetches.iter() {
            let (Some(uid), Some(body)) = (f.uid, f.body()) else { continue };
            if let Some((id, _)) = missing.iter().find(|(_, u)| *u == uid) {
                s.store_full(*id, body, &mime::summarize(body, 0))?;
                loaded += 1;
            }
        }
    }
    session.keep();
    Ok(loaded)
}

/// Inhalte älterer Mails im Hintergrund nachladen (Tempo, Kai 14.12.2026): Vom Abgleich kommen nur die neuesten
/// Mails mit Inhalt, ältere nur mit Kopf. Damit sich jede Mail sofort öffnet und die Suche auch ihren Text
/// findet, holt das hier nach und nach die Inhalte seit `since`, neueste zuerst, höchstens `max` Stück.
/// Mails über 2 MB bleiben dem Öffnen überlassen. Liefert, wie viele erledigt wurden (0 = nichts mehr zu tun).
pub(crate) fn prefetch_bodies(store: &Mutex<Store>, account: &AccountRow, since: i64, max: u32) -> Result<u32> {
    let todo = store.lock().unwrap().header_only(account.id, since, max)?;
    if todo.is_empty() {
        return Ok(0);
    }
    let mut session = connect_account(store, account)?;
    let result = (|| {
        let mut loaded = 0u32;
        // Ordner für Ordner, in der Reihenfolge der Liste (neueste zuerst).
        let mut paths: Vec<String> = vec![];
        for (_, path, _) in &todo {
            if !paths.contains(path) {
                paths.push(path.clone());
            }
        }
        for path in paths {
            let in_folder: Vec<(i64, u32)> =
                todo.iter().filter(|(_, p, _)| *p == path).map(|(id, _, uid)| (*id, *uid)).collect();
            if session.examine(&path).is_err() {
                let ids: Vec<i64> = in_folder.iter().map(|(id, _)| *id).collect();
                store.lock().unwrap().skip_prefetch(&ids)?;
                continue;
            }
            for chunk in in_folder.chunks(25) {
                let uids: Vec<u32> = chunk.iter().map(|(_, u)| *u).collect();
                let sizes = session.uid_fetch(uid_set(&uids), "(UID RFC822.SIZE)").map_err(conn_err)?;
                let small: Vec<u32> = sizes
                    .iter()
                    .filter_map(|f| Some((f.uid?, f.size.unwrap_or(0))))
                    .filter(|(_, size)| *size <= FULL_FETCH_LIMIT)
                    .map(|(u, _)| u)
                    .collect();
                let mut got: Vec<(i64, mime::Parsed, Vec<u8>)> = vec![];
                if !small.is_empty() {
                    let fetches = session.uid_fetch(uid_set(&small), "(UID BODY.PEEK[])").map_err(conn_err)?;
                    for f in fetches.iter() {
                        let (Some(uid), Some(body)) = (f.uid, f.body()) else { continue };
                        if let Some((id, _)) = chunk.iter().find(|(_, u)| *u == uid) {
                            // Zerlegen ohne Datenbanksperre.
                            got.push((*id, mime::summarize(body, 0), body.to_vec()));
                        }
                    }
                }
                let s = store.lock().unwrap();
                let tx = s.conn.unchecked_transaction()?;
                for (id, parsed, raw) in &got {
                    s.store_full(*id, raw, parsed)?;
                }
                // Zu groß oder auf dem Server nicht mehr da: nicht jedes Mal wieder versuchen.
                let missing: Vec<i64> = chunk
                    .iter()
                    .map(|(id, _)| *id)
                    .filter(|id| !got.iter().any(|(g, _, _)| g == id))
                    .collect();
                s.skip_prefetch(&missing)?;
                tx.commit()?;
                loaded += got.len() as u32;
            }
        }
        let _ = loaded;
        // Alles aus `todo` ist jetzt geladen oder für später ausgeklammert.
        Ok(todo.len() as u32)
    })();
    session.finish(&result);
    result
}

/// Eine einzelne große Mail beim Öffnen nachladen.
pub(crate) fn fetch_raw(
    store: &Mutex<Store>,
    account: &AccountRow,
    folder_path: &str,
    uid: u32,
) -> Result<Vec<u8>> {
    match fetch_raw_once(store, account, folder_path, uid) {
        // Eine offen gehaltene Verbindung kann inzwischen tot sein: einmal frisch versuchen.
        Err(Mail42Error::Connection(_)) => {
            forget_connections();
            fetch_raw_once(store, account, folder_path, uid)
        }
        other => other,
    }
}

fn fetch_raw_once(store: &Mutex<Store>, account: &AccountRow, folder_path: &str, uid: u32) -> Result<Vec<u8>> {
    let mut session = connect_account(store, account)?;
    session.examine(folder_path).map_err(conn_err)?;
    let fetches = session
        .uid_fetch(uid.to_string(), "(UID BODY.PEEK[])")
        .map_err(conn_err)?;
    let raw = fetches
        .iter()
        .find_map(|f| f.body().map(|b| b.to_vec()))
        .ok_or_else(|| Mail42Error::NotFound("Nachricht auf dem Server".into()))?;
    session.keep();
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
    if crate::team::is_internal(k) {
        return Some(k.to_string());
    }
    Some(crate::team::decode(k))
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

/// Rollen und Anzeigenamen für alle Ordner eines Kontos. Jede Rolle (Gesendet,
/// Entwürfe, …) bekommt genau EIN Ordner, sonst stehen „Gesendet“ & Co. mehrfach in
/// der Leiste. Vorrang: vom Server markiert (SPECIAL-USE), dann oberste Ebene, dann
/// die Reihenfolge des Servers. Die übrigen bleiben normale Ordner mit ihrem
/// eigenen Namen; heißt der genauso wie ein anderer, steht der ganze Pfad da.
fn assign_roles(listed: &[(String, String, Vec<String>)]) -> Vec<(String, String, FolderRole, String)> {
    let detected: Vec<(FolderRole, bool)> = listed
        .iter()
        .map(|(path, delim, attrs)| {
            let role = detect_role(path, delim, attrs);
            let marked = attrs
                .iter()
                .any(|a| matches!(a.as_str(), "sent" | "drafts" | "trash" | "junk" | "archive"));
            (role, marked)
        })
        .collect();
    let mut winner: std::collections::HashMap<&'static str, usize> = Default::default();
    for (i, (role, _)) in detected.iter().enumerate() {
        if *role == FolderRole::Other {
            continue;
        }
        let rank = |j: usize| {
            let (path, delim, _) = &listed[j];
            (!detected[j].1, path.matches(delim.as_str()).count())
        };
        match winner.get(role.as_str()) {
            Some(&j) if rank(j) <= rank(i) => {}
            _ => {
                winner.insert(role.as_str(), i);
            }
        }
    }
    let mut out: Vec<(String, String, FolderRole, String)> = vec![];
    for (i, (path, delim, _)) in listed.iter().enumerate() {
        let mut role = detected[i].0;
        if role != FolderRole::Other && winner.get(role.as_str()) != Some(&i) {
            role = FolderRole::Other;
        }
        out.push((path.clone(), delim.clone(), role, display_name(path, delim, role)));
    }
    // Gleiche Namen (z. B. „Gesendet“ als Rolle und „INBOX.Gesendet“) auseinanderhalten.
    let names: Vec<String> = out.iter().map(|o| o.3.clone()).collect();
    for (i, o) in out.iter_mut().enumerate() {
        if o.2 == FolderRole::Other && names.iter().enumerate().any(|(j, n)| j != i && *n == o.3) {
            o.3 = decode_utf7(&o.0).replace(o.1.as_str(), " / ");
        }
    }
    let mut seen: std::collections::HashMap<String, u32> = Default::default();
    for o in out.iter_mut() {
        let n = seen.entry(o.3.clone()).or_insert(0);
        *n += 1;
        if *n > 1 {
            o.3 = format!("{} ({})", o.3, n);
        }
    }
    out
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

/// Gegenstück zu [`decode_utf7`]: „Entwürfe“ wird „Entw&APw-rfe“.
pub(crate) fn encode_utf7(s: &str) -> String {
    use base64::Engine as _;
    let engine = base64::engine::GeneralPurpose::new(
        &base64::alphabet::STANDARD,
        base64::engine::GeneralPurposeConfig::new().with_encode_padding(false),
    );
    let mut out = String::new();
    let mut wide: Vec<u16> = vec![];
    let flush = |wide: &mut Vec<u16>, out: &mut String| {
        if wide.is_empty() {
            return;
        }
        let bytes: Vec<u8> = wide.iter().flat_map(|u| u.to_be_bytes()).collect();
        out.push('&');
        out.push_str(&engine.encode(bytes).replace('/', ","));
        out.push('-');
        wide.clear();
    };
    for c in s.chars() {
        if (' '..='~').contains(&c) {
            flush(&mut wide, &mut out);
            if c == '&' {
                out.push_str("&-");
            } else {
                out.push(c);
            }
        } else {
            let mut buf = [0u16; 2];
            wide.extend_from_slice(c.encode_utf16(&mut buf));
        }
    }
    flush(&mut wide, &mut out);
    out
}

/// Legt einen Ordner auf dem Server an (unter `parent`, sonst oben) und merkt ihn gleich in der Datenbank.
/// Gibt die Nummer des Ordners zurück.
pub(crate) fn create_folder(
    store: &Mutex<Store>,
    account: &AccountRow,
    name: &str,
    parent: Option<(String, String, u32)>,
) -> Result<i64> {
    let mut session = connect_account(store, account)?;
    let r = (|| {
        let known = store.lock().unwrap().folders(account.id).unwrap_or_default();
        let delim = match &parent {
            Some((_, d, _)) => d.clone(),
            // Erst den Trenner nehmen, den die Ordner beim Abgleich mitgebracht haben: Die Antwort auf
            // LIST "" "" lässt sich nicht bei jedem Server lesen (Dovecot mit „INBOX.“ gab sonst „/“).
            None if known.iter().any(|f| !f.delim.is_empty()) => {
                known.iter().find(|f| !f.delim.is_empty()).map(|f| f.delim.clone()).unwrap_or_default()
            }
            None => session
                .list(Some(""), Some(""))
                .ok()
                .and_then(|l| l.iter().next().and_then(|n| n.delimiter().map(str::to_string)))
                .unwrap_or_else(|| "/".into()),
        };
        let leaf = encode_utf7(name);
        // Manche Server (z. B. Courier, Dovecot bei Strato) haben alle eigenen Ordner unter „INBOX.“.
        // Dann gehört ein neuer Ordner „oben“ dorthin (Kai 12.12.2026: „Client tried to access
        // nonexistent namespace … prefixed with: INBOX.“).
        let prefix = match &parent {
            Some(_) => String::new(),
            None => top_prefix(&known, &delim),
        };
        let mut path = match &parent {
            Some((p, d, _)) => format!("{p}{d}{leaf}"),
            None => format!("{prefix}{leaf}"),
        };
        let mut made = session.create(&path);
        if let Err(e) = &made {
            let text = e.to_string().to_lowercase();
            if parent.is_none() && prefix.is_empty() && (text.contains("namespace") || text.contains("prefix")) {
                path = format!("INBOX{delim}{leaf}");
                made = session.create(&path);
            }
        }
        if let Err(e) = made {
            // Gibt es ihn schon, ist das kein Fehler.
            let exists = session
                .list(Some(""), Some(&path))
                .map(|l| l.iter().next().is_some())
                .unwrap_or(false);
            if !exists {
                return Err(conn_err(e));
            }
        }
        let _ = session.subscribe(&path);
        let depth = path.matches(delim.as_str()).count() as u32;
        store
            .lock()
            .unwrap()
            .upsert_folder(account.id, &path, name, FolderRole::Other, depth, &delim)
    })();
    session.finish(&r);
    r
}

/// Liegen alle Ordner außer dem Eingang unter „INBOX<Trenner>“, ist das der Platz für neue Ordner oben.
pub(crate) fn top_prefix(folders: &[crate::store::FolderRow], delim: &str) -> String {
    let inbox = format!("INBOX{delim}");
    let others: Vec<_> = folders.iter().filter(|f| !f.path.eq_ignore_ascii_case("INBOX")).collect();
    if !others.is_empty() && others.iter().all(|f| f.path.to_uppercase().starts_with(&inbox.to_uppercase())) {
        let first = &others[0].path;
        first[..inbox.len()].to_string()
    } else {
        String::new()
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
        for name in ["Entwürfe", "Gelöschte Elemente", "A&B", "Plain", "Büro/Ä", "日本"] {
            assert_eq!(decode_utf7(&encode_utf7(name)), name);
        }
        assert_eq!(encode_utf7("Entwürfe"), "Entw&APw-rfe");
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
        let l = |p: &str, a: &[&str]| (p.to_string(), ".".to_string(), a.iter().map(|x| x.to_string()).collect::<Vec<_>>());
        let got = assign_roles(&[
            l("INBOX", &[]),
            l("Sent", &[]),
            l("INBOX.Sent", &["sent"]),
            l("Gesendet", &[]),
            l("INBOX.Gesendet", &[]),
            l("Trash", &[]),
        ]);
        let roles: Vec<_> = got.iter().map(|g| (g.0.as_str(), g.2, g.3.as_str())).collect();
        assert_eq!(roles.iter().filter(|r| r.1 == FolderRole::Sent).count(), 1);
        assert_eq!(roles[2], ("INBOX.Sent", FolderRole::Sent, "Gesendet"));
        assert_eq!(roles[1], ("Sent", FolderRole::Other, "Sent"));
        assert_eq!(roles[3], ("Gesendet", FolderRole::Other, "Gesendet (2)"));
        assert_eq!(roles[4], ("INBOX.Gesendet", FolderRole::Other, "INBOX / Gesendet"));
    }
}

#[cfg(test)]
mod password_hint_tests {
    use super::password_hint;

    #[test]
    fn google_gets_app_password_hint() {
        let t = password_hint("imap.gmail.com", "Invalid credentials");
        assert!(t.contains("App-Passwort"));
        assert!(t.contains("Invalid credentials"));
        assert_eq!(password_hint("mail.example.de", "nope"), "nope");
    }
}

#[cfg(test)]
mod skip_tests {
    use super::unchanged;

    #[test]
    fn unchanged_folders_are_skipped() {
        // Gleicher Fingerabdruck mit HIGHESTMODSEQ: überspringen, egal wie alt.
        assert!(unchanged("1:50:49:7:49|100", "1:50:49:7:49", true, 100_000));
        // Ohne HIGHESTMODSEQ höchstens 10 Minuten.
        assert!(unchanged("1:50:49:0:49|100", "1:50:49:0:49", false, 500));
        assert!(!unchanged("1:50:49:0:49|100", "1:50:49:0:49", false, 800));
        // Neue Mail (UIDNEXT) oder noch nie abgeglichen: abgleichen.
        assert!(!unchanged("1:50:49:7:49|100", "1:51:50:8:49", true, 200));
        assert!(!unchanged("", "1:50:49:7:49", true, 200));
    }
}

#[cfg(test)]
mod prefix_tests {
    use super::top_prefix;
    use crate::model::FolderRole;
    use crate::store::FolderRow;

    fn f(path: &str) -> FolderRow {
        FolderRow { id: 0, account_id: 1, path: path.into(), name: path.into(), role: FolderRole::Other, depth: 0, uidvalidity: 0, delim: ".".into(), unread: 0 }
    }

    #[test]
    fn new_top_folders_go_under_inbox_when_the_server_wants_it() {
        // Strato/Courier: alles unter „INBOX.“.
        assert_eq!(top_prefix(&[f("INBOX"), f("INBOX.Sent"), f("INBOX.Trash")], "."), "INBOX.");
        // Normaler Server: oben.
        assert_eq!(top_prefix(&[f("INBOX"), f("Sent"), f("INBOX.Projekte")], "."), "");
        assert_eq!(top_prefix(&[f("INBOX")], "."), "");
    }
}

#[cfg(test)]
mod set_length_tests {
    use super::*;

    #[test]
    fn long_uid_lists_are_split_below_the_limit() {
        let uids: Vec<u32> = (0..20_000u32).map(|i| i * 3 + 100_000).collect();
        let sets = uid_sets(&uids, MAX_SET_BYTES);
        assert!(sets.len() > 1);
        assert!(sets.iter().all(|s| s.len() <= MAX_SET_BYTES));
        let count: usize = sets.iter().map(|s| s.split(',').count()).sum();
        assert_eq!(count, uids.len());
        assert_eq!(uid_sets(&[1, 2, 3, 7], MAX_SET_BYTES), vec!["1:3,7".to_string()]);
        assert!(uid_sets(&[], MAX_SET_BYTES).is_empty());
    }
}
