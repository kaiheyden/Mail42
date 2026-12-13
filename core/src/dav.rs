//! Abgleich von Kalendern und Adressbüchern mit einem Server (CalDAV und CardDAV).
//!
//! Eine „Verbindung“ ist eine Serveradresse mit Benutzername und Passwort. Mail42 findet darunter
//! alle Kalender und Adressbücher, holt Neues und Geändertes und bringt eigene Änderungen hin.
//! Gilt auf beiden Seiten etwas als geändert, gewinnt der Server.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use base64::Engine as _;
use rusqlite::params;

use crate::calendar;
use crate::contacts;
use crate::error::{Mail42Error, Result};
use crate::model::DavConnection;
use crate::store::Store;

// ---------- Ein sehr kleiner XML-Leser ----------

#[derive(Debug, Default, Clone)]
pub(crate) struct Node {
    /// Name ohne Namensraum, klein geschrieben.
    pub name: String,
    pub attrs: Vec<(String, String)>,
    pub text: String,
    pub children: Vec<Node>,
}

impl Node {
    pub fn child(&self, name: &str) -> Option<&Node> {
        self.children.iter().find(|c| c.name == name)
    }

    /// Das erste Element mit diesem Namen, egal wie tief.
    pub fn find(&self, name: &str) -> Option<&Node> {
        self.children.iter().find_map(|c| {
            if c.name == name {
                Some(c)
            } else {
                c.find(name)
            }
        })
    }

    pub fn attr(&self, name: &str) -> Option<&str> {
        self.attrs
            .iter()
            .find(|(k, _)| k == name)
            .map(|(_, v)| v.as_str())
    }
}

fn entities(text: &str) -> String {
    if !text.contains('&') {
        return text.to_string();
    }
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find('&') {
        out.push_str(&rest[..at]);
        rest = &rest[at..];
        let Some(end) = rest.find(';').filter(|e| *e <= 10) else {
            out.push('&');
            rest = &rest[1..];
            continue;
        };
        let name = &rest[1..end];
        let ch = match name {
            "amp" => Some('&'),
            "lt" => Some('<'),
            "gt" => Some('>'),
            "quot" => Some('"'),
            "apos" => Some('\''),
            _ => name
                .strip_prefix("#x")
                .or_else(|| name.strip_prefix("#X"))
                .and_then(|h| u32::from_str_radix(h, 16).ok())
                .or_else(|| name.strip_prefix('#').and_then(|d| d.parse().ok()))
                .and_then(char::from_u32),
        };
        match ch {
            Some(c) => {
                out.push(c);
                rest = &rest[end + 1..];
            }
            None => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

fn local_name(name: &str) -> String {
    name.rsplit(':').next().unwrap_or(name).to_ascii_lowercase()
}

/// Liest XML in einen Baum. Namensräume werden weggelassen, Unlesbares übersprungen.
pub(crate) fn parse_xml(text: &str) -> Node {
    let mut stack: Vec<Node> = vec![Node::default()];
    let mut rest = text;
    fn close(stack: &mut Vec<Node>) {
        if stack.len() > 1 {
            let done = stack.pop().expect("nicht leer");
            stack.last_mut().expect("nicht leer").children.push(done);
        }
    }
    while !rest.is_empty() {
        let Some(open) = rest.find('<') else {
            stack.last_mut().expect("nicht leer").text += &entities(rest);
            break;
        };
        if open > 0 {
            stack.last_mut().expect("nicht leer").text += &entities(&rest[..open]);
        }
        rest = &rest[open..];
        if let Some(r) = rest.strip_prefix("<![CDATA[") {
            let end = r.find("]]>").unwrap_or(r.len());
            stack.last_mut().expect("nicht leer").text += &r[..end];
            rest = r.get(end + 3..).unwrap_or("");
        } else if let Some(r) = rest.strip_prefix("<!--") {
            rest = r.find("-->").and_then(|e| r.get(e + 3..)).unwrap_or("");
        } else if rest.starts_with("<?") || rest.starts_with("<!") {
            rest = rest.find('>').and_then(|e| rest.get(e + 1..)).unwrap_or("");
        } else if rest.starts_with("</") {
            close(&mut stack);
            rest = rest.find('>').and_then(|e| rest.get(e + 1..)).unwrap_or("");
        } else {
            // Ende des Tags suchen, Anführungszeichen beachten.
            let mut quote: Option<char> = None;
            let mut end = rest.len();
            for (i, c) in rest.char_indices().skip(1) {
                match (quote, c) {
                    (Some(q), c) if c == q => quote = None,
                    (None, '"') | (None, '\'') => quote = Some(c),
                    (None, '>') => {
                        end = i;
                        break;
                    }
                    _ => {}
                }
            }
            let inner = rest.get(1..end).unwrap_or("");
            let self_closing = inner.ends_with('/');
            let inner = inner.trim_end_matches('/');
            let (name, tail) = inner.split_once(char::is_whitespace).unwrap_or((inner, ""));
            let mut node = Node {
                name: local_name(name.trim()),
                ..Node::default()
            };
            let mut tail = tail.trim_start();
            while let Some(eq) = tail.find('=') {
                let key = local_name(tail[..eq].trim());
                let after = tail[eq + 1..].trim_start();
                let Some(q) = after.chars().next().filter(|c| *c == '"' || *c == '\'') else {
                    break;
                };
                let Some(close_at) = after[1..].find(q) else {
                    break;
                };
                node.attrs.push((key, entities(&after[1..1 + close_at])));
                tail = after[close_at + 2..].trim_start();
            }
            stack.push(node);
            if self_closing {
                close(&mut stack);
            }
            rest = rest.get(end + 1..).unwrap_or("");
        }
    }
    while stack.len() > 1 {
        close(&mut stack);
    }
    stack.pop().unwrap_or_default()
}

fn xml_escape(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
}

// ---------- HTTP ----------

#[derive(Clone)]
pub(crate) enum Auth {
    Basic(String, String),
    Bearer(String),
    /// Öffentliche Links (Kalender-Abos).
    None,
}

pub(crate) struct Http {
    agent: ureq::Agent,
    auth: Auth,
}

pub(crate) struct Reply {
    pub status: u16,
    pub etag: String,
    pub body: String,
}

impl Reply {
    fn ok(&self) -> bool {
        (200..300).contains(&self.status)
    }
}

/// `https://host:port` einer Adresse.
fn origin(url: &str) -> &str {
    let after = url.find("://").map(|i| i + 3).unwrap_or(0);
    match url[after..].find('/') {
        Some(slash) => &url[..after + slash],
        None => url,
    }
}

/// Der Pfad einer Adresse, mit führendem „/“.
fn path_of(url: &str) -> &str {
    let o = origin(url);
    let p = &url[o.len()..];
    if p.is_empty() {
        "/"
    } else {
        p
    }
}

/// Macht aus einem Verweis des Servers (oft nur ein Pfad) eine volle Adresse.
fn resolve(base: &str, href: &str) -> String {
    let href = href.trim();
    if href.starts_with("http://") || href.starts_with("https://") {
        href.to_string()
    } else if href.starts_with('/') {
        format!("{}{href}", origin(base))
    } else {
        let dir = match base.rfind('/') {
            Some(i) if i >= origin(base).len() => &base[..=i],
            _ => base,
        };
        if dir.ends_with('/') {
            format!("{dir}{href}")
        } else {
            format!("{dir}/{href}")
        }
    }
}

/// Zwei Pfade meinen dasselbe, auch wenn einer „%40“ und der andere „@“ schreibt oder ein „/“ am Ende fehlt.
fn same_path(a: &str, b: &str) -> bool {
    fn norm(p: &str) -> String {
        let p = path_of(p).trim_end_matches('/');
        let mut out = String::new();
        let bytes = p.as_bytes();
        let mut i = 0;
        while i < bytes.len() {
            if bytes[i] == b'%'
                && i + 2 < bytes.len()
                && p.is_char_boundary(i + 1)
                && p.is_char_boundary(i + 3)
            {
                if let Ok(v) = u8::from_str_radix(&p[i + 1..i + 3], 16) {
                    out.push(v as char);
                    i += 3;
                    continue;
                }
            }
            out.push(bytes[i] as char);
            i += 1;
        }
        out
    }
    norm(a) == norm(b)
}

impl Http {
    pub fn new(auth: Auth) -> Result<Http> {
        let tls = native_tls::TlsConnector::new()
            .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
        Ok(Http {
            agent: ureq::AgentBuilder::new()
                .user_agent(crate::USER_AGENT)
                .tls_connector(Arc::new(tls))
                .timeout(Duration::from_secs(40))
                .redirects(0)
                .build(),
            auth,
        })
    }

    /// Schickt eine Anfrage und folgt Weiterleitungen selbst, damit Methode und Inhalt erhalten bleiben.
    pub fn send(
        &self,
        method: &str,
        url: &str,
        headers: &[(&str, &str)],
        body: Option<&str>,
    ) -> Result<Reply> {
        let mut target = url.to_string();
        for _ in 0..6 {
            let mut request = self
                .agent
                .request(method, &target)
                .set("User-Agent", "Mail42");
            request = match &self.auth {
                Auth::Basic(user, password) => request.set(
                    "Authorization",
                    &format!(
                        "Basic {}",
                        base64::engine::general_purpose::STANDARD
                            .encode(format!("{user}:{password}"))
                    ),
                ),
                Auth::Bearer(token) => request.set("Authorization", &format!("Bearer {token}")),
                Auth::None => request,
            };
            for (k, v) in headers {
                request = request.set(k, v);
            }
            let result = match body {
                Some(b) => request.send_string(b),
                None => request.call(),
            };
            let response = match result {
                Ok(r) => r,
                Err(ureq::Error::Status(_, r)) => r,
                Err(e) => {
                    let detail = e.to_string().to_lowercase();
                    let why = if detail.contains("certificate") || detail.contains("tls") {
                        "Die sichere Verbindung kam nicht zustande (Zertifikat des Servers)."
                    } else {
                        "Bitte die Adresse und die Internetverbindung prüfen."
                    };
                    return Err(Mail42Error::Connection(format!(
                        "{} ist nicht erreichbar. {why}",
                        origin(&target)
                    )));
                }
            };
            let status = response.status();
            if matches!(status, 301 | 302 | 303 | 307 | 308) {
                if let Some(location) = response.header("Location") {
                    target = resolve(&target, location);
                    continue;
                }
            }
            if status == 401 || status == 403 {
                return Err(Mail42Error::Authentication(format!(
                    "{} lehnt die Anmeldung ab. Stimmen Benutzername und Passwort?",
                    origin(&target)
                )));
            }
            let etag = response.header("ETag").unwrap_or("").to_string();
            let body = response.into_string().unwrap_or_default();
            return Ok(Reply { status, etag, body });
        }
        Err(Mail42Error::Connection(format!(
            "{} leitet immer weiter.",
            origin(url)
        )))
    }
}

// ---------- WebDAV ----------

/// Eine Antwortzeile des Servers: der Verweis und seine Eigenschaften.
struct Entry {
    href: String,
    props: Node,
}

fn multistatus(body: &str) -> Vec<Entry> {
    let root = parse_xml(body);
    let Some(ms) = root.find("multistatus") else {
        return vec![];
    };
    ms.children
        .iter()
        .filter(|r| r.name == "response")
        .map(|r| {
            let mut props = Node::default();
            for stat in r.children.iter().filter(|c| c.name == "propstat") {
                let good = stat
                    .child("status")
                    .map(|s| s.text.contains(" 200"))
                    .unwrap_or(true);
                if let (true, Some(p)) = (good, stat.child("prop")) {
                    props.children.extend(p.children.iter().cloned());
                }
            }
            Entry {
                href: r
                    .child("href")
                    .map(|h| h.text.trim().to_string())
                    .unwrap_or_default(),
                props,
            }
        })
        .collect()
}

const NAMESPACES: &str = r#"xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" xmlns:R="urn:ietf:params:xml:ns:carddav" xmlns:A="http://apple.com/ns/ical/""#;

fn propfind(http: &Http, url: &str, depth: &str, props: &str) -> Result<Vec<Entry>> {
    let body = format!(
        r#"<?xml version="1.0" encoding="utf-8"?><D:propfind {NAMESPACES}><D:prop>{props}</D:prop></D:propfind>"#
    );
    let reply = http.send(
        "PROPFIND",
        url,
        &[
            ("Depth", depth),
            ("Content-Type", "application/xml; charset=utf-8"),
        ],
        Some(&body),
    )?;
    if !reply.ok() {
        return Err(Mail42Error::Connection(format!(
            "{} antwortet mit Fehler {} auf die Frage nach {}.",
            origin(url),
            reply.status,
            path_of(url)
        )));
    }
    Ok(multistatus(&reply.body))
}

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Collection {
    pub url: String,
    pub name: String,
    pub color: String,
}

#[derive(Debug, Default)]
pub(crate) struct Found {
    pub calendars: Vec<Collection>,
    pub books: Vec<Collection>,
}

fn with_scheme(url: &str) -> String {
    let u = url.trim();
    if u.starts_with("http://") || u.starts_with("https://") {
        u.to_string()
    } else {
        format!("https://{u}")
    }
}

fn href_in(entries: &[Entry], prop: &str) -> Option<String> {
    entries.iter().find_map(|e| {
        e.props
            .child(prop)
            .and_then(|p| p.find("href"))
            .map(|h| h.text.trim().to_string())
            .filter(|h| !h.is_empty())
    })
}

/// Findet unter der Adresse alle Kalender und Adressbücher des angemeldeten Benutzers.
pub(crate) fn discover(http: &Http, url: &str) -> Result<Found> {
    let base = with_scheme(url);
    let ask = "<D:current-user-principal/>";
    let mut first = propfind(http, &base, "0", ask);
    let mut start = base.clone();
    let bare = path_of(&base) == "/";
    if bare && !matches!(&first, Ok(list) if href_in(list, "current-user-principal").is_some()) {
        // Nur der Servername: Die übliche Startadresse führt weiter.
        for well_known in ["/.well-known/caldav", "/.well-known/carddav"] {
            let candidate = format!("{}{well_known}", origin(&base));
            if let Ok(list) = propfind(http, &candidate, "0", ask) {
                if href_in(&list, "current-user-principal").is_some() {
                    first = Ok(list);
                    start = candidate;
                    break;
                }
            }
        }
    }
    let mut homes: Vec<String> = vec![];
    match first {
        Ok(list) => {
            if let Some(principal) = href_in(&list, "current-user-principal") {
                let principal = resolve(&start, &principal);
                let sets = propfind(
                    http,
                    &principal,
                    "0",
                    "<C:calendar-home-set/><R:addressbook-home-set/>",
                )?;
                for prop in ["calendar-home-set", "addressbook-home-set"] {
                    if let Some(home) = href_in(&sets, prop) {
                        let home = resolve(&principal, &home);
                        if !homes.iter().any(|h| same_path(h, &home)) {
                            homes.push(home);
                        }
                    }
                }
            }
        }
        Err(e @ Mail42Error::Authentication(_)) => return Err(e),
        Err(e) if bare => return Err(e),
        Err(_) => {}
    }
    if homes.is_empty() {
        // Kein Benutzerverzeichnis gefunden: die Adresse selbst ist der Ordner oder der Kalender.
        homes.push(base.clone());
    }
    let mut found = Found::default();
    for home in homes {
        let list = propfind(
            http,
            &home,
            "1",
            "<D:resourcetype/><D:displayname/><A:calendar-color/><C:supported-calendar-component-set/>",
        )?;
        for entry in list {
            let Some(kind) = entry.props.child("resourcetype") else {
                continue;
            };
            let url = resolve(&home, &entry.href);
            let url = if url.ends_with('/') {
                url
            } else {
                format!("{url}/")
            };
            let name = entry
                .props
                .child("displayname")
                .map(|d| d.text.trim().to_string())
                .filter(|n| !n.is_empty())
                .unwrap_or_else(|| {
                    path_of(&url)
                        .trim_end_matches('/')
                        .rsplit('/')
                        .next()
                        .unwrap_or("")
                        .to_string()
                });
            if kind.child("calendar").is_some() {
                let comps: Vec<&str> = entry
                    .props
                    .child("supported-calendar-component-set")
                    .map(|s| s.children.iter().filter_map(|c| c.attr("name")).collect())
                    .unwrap_or_default();
                if !comps.is_empty() && !comps.iter().any(|c| c.eq_ignore_ascii_case("VEVENT")) {
                    continue; // nur Aufgaben oder Notizen
                }
                let color: String = entry
                    .props
                    .child("calendar-color")
                    .map(|c| c.text.trim().chars().take(7).collect())
                    .filter(|c: &String| c.len() == 7 && c.starts_with('#'))
                    .unwrap_or_default();
                if !found.calendars.iter().any(|c| same_path(&c.url, &url)) {
                    found.calendars.push(Collection { url, name, color });
                }
            } else if kind.child("addressbook").is_some()
                && !found.books.iter().any(|c| same_path(&c.url, &url))
            {
                found.books.push(Collection {
                    url,
                    name,
                    color: String::new(),
                });
            }
        }
    }
    // Google: Liefert die Liste keinen Kalender, gibt es den Hauptkalender trotzdem immer.
    if found.calendars.is_empty() {
        if let Some(rest) = base.split("apidata.googleusercontent.com/caldav/v2/").nth(1) {
            if let Some(user) = rest.split('/').next().filter(|u| !u.is_empty()) {
                found.calendars.push(Collection {
                    url: format!("https://apidata.googleusercontent.com/caldav/v2/{user}/events/"),
                    name: "Kalender".into(),
                    color: String::new(),
                });
            }
        }
    }
    Ok(found)
}

/// Alle Einträge eines Ordners: Pfad und Stand (ETag).
fn listing(http: &Http, url: &str) -> Result<HashMap<String, String>> {
    let list = propfind(http, url, "1", "<D:getetag/><D:resourcetype/>")?;
    Ok(list
        .into_iter()
        .filter(|e| !same_path(&e.href, url))
        .filter(|e| {
            e.props
                .child("resourcetype")
                .map(|r| r.child("collection").is_none())
                .unwrap_or(true)
        })
        .filter_map(|e| {
            let etag = e.props.child("getetag")?.text.trim().to_string();
            Some((path_of(&resolve(url, &e.href)).to_string(), etag))
        })
        .collect())
}

/// Alle Termine eines Kalenders über REPORT calendar-query (nur href und ETag).
fn listing_by_query(http: &Http, url: &str) -> Result<HashMap<String, String>> {
    let body = format!(
        r#"<?xml version="1.0" encoding="utf-8"?><C:calendar-query {NAMESPACES}><D:prop><D:getetag/></D:prop><C:filter><C:comp-filter name="VCALENDAR"><C:comp-filter name="VEVENT"/></C:comp-filter></C:filter></C:calendar-query>"#
    );
    let reply = http.send(
        "REPORT",
        url,
        &[("Depth", "1"), ("Content-Type", "application/xml; charset=utf-8")],
        Some(&body),
    )?;
    if !reply.ok() {
        return Err(Mail42Error::Connection(format!(
            "{} antwortet mit Fehler {} auf die Terminabfrage.",
            origin(url),
            reply.status
        )));
    }
    Ok(multistatus(&reply.body)
        .into_iter()
        .filter(|e| !same_path(&e.href, url))
        .filter_map(|e| {
            let etag = e.props.child("getetag")?.text.trim().to_string();
            Some((path_of(&resolve(url, &e.href)).to_string(), etag))
        })
        .collect())
}

/// Holt den Inhalt vieler Einträge auf einmal; kann der Server das nicht, einzeln.
fn fetch(
    http: &Http,
    url: &str,
    hrefs: &[String],
    calendar: bool,
) -> Result<Vec<(String, String, String)>> {
    let (report, data, data_name) = if calendar {
        ("C:calendar-multiget", "C:calendar-data", "calendar-data")
    } else {
        ("R:addressbook-multiget", "R:address-data", "address-data")
    };
    let mut out = vec![];
    for chunk in hrefs.chunks(40) {
        let list: String = chunk
            .iter()
            .map(|h| format!("<D:href>{}</D:href>", xml_escape(h)))
            .collect();
        let body = format!(
            r#"<?xml version="1.0" encoding="utf-8"?><{report} {NAMESPACES}><D:prop><D:getetag/><{data}/></D:prop>{list}</{report}>"#
        );
        let reply = http.send(
            "REPORT",
            url,
            &[
                ("Depth", "1"),
                ("Content-Type", "application/xml; charset=utf-8"),
            ],
            Some(&body),
        )?;
        let mut got: Vec<(String, String, String)> = if reply.ok() {
            multistatus(&reply.body)
                .into_iter()
                .filter_map(|e| {
                    let text = e.props.child(data_name)?.text.clone();
                    let etag = e
                        .props
                        .child("getetag")
                        .map(|t| t.text.trim().to_string())
                        .unwrap_or_default();
                    Some((path_of(&resolve(url, &e.href)).to_string(), etag, text))
                })
                .collect()
        } else {
            vec![]
        };
        // Was die Sammelabfrage nicht geliefert hat, einzeln holen.
        for href in chunk {
            if got.iter().any(|(h, _, _)| same_path(h, href)) {
                continue;
            }
            let reply = http.send("GET", &resolve(url, href), &[], None)?;
            if reply.ok() {
                got.push((href.clone(), reply.etag.clone(), reply.body));
            }
        }
        out.append(&mut got);
    }
    Ok(out)
}

fn file_name(uid: &str) -> String {
    let clean: String = uid
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-') {
                c
            } else {
                '-'
            }
        })
        .collect();
    if clean.is_empty() {
        "eintrag".into()
    } else {
        clean
    }
}

/// Was ein Abgleich bewegt hat.
#[derive(Debug, Default, Clone, Copy, PartialEq)]
pub(crate) struct Moved {
    pub pulled: u32,
    pub pushed: u32,
    pub removed: u32,
}

impl std::ops::AddAssign for Moved {
    fn add_assign(&mut self, o: Moved) {
        self.pulled += o.pulled;
        self.pushed += o.pushed;
        self.removed += o.removed;
    }
}

fn lock(store: &Mutex<Store>) -> std::sync::MutexGuard<'_, Store> {
    store.lock().unwrap_or_else(|p| p.into_inner())
}

/// Bringt eine eigene Änderung zum Server. Gibt Pfad und Stand zurück, oder `None` bei einem Konflikt
/// (dann gewinnt der Server, und der Eintrag wird neu geholt).
#[allow(clippy::too_many_arguments)]
fn upload(
    http: &Http,
    collection: &str,
    href: &str,
    etag: &str,
    uid: &str,
    kind: &str,
    extension: &str,
    body: &str,
) -> Result<Option<(String, String)>> {
    let target = if href.is_empty() {
        format!("{collection}{}.{extension}", file_name(uid))
    } else {
        resolve(collection, href)
    };
    let mut headers = vec![("Content-Type", kind)];
    if href.is_empty() {
        headers.push(("If-None-Match", "*"));
    } else if !etag.is_empty() {
        headers.push(("If-Match", etag));
    }
    let reply = http.send("PUT", &target, &headers, Some(body))?;
    if reply.status == 412 {
        return Ok(None);
    }
    if !reply.ok() {
        return Err(Mail42Error::Connection(format!(
            "Der Server nimmt die Änderung nicht an (Fehler {}).",
            reply.status
        )));
    }
    Ok(Some((path_of(&target).to_string(), reply.etag)))
}

fn sync_calendar(http: &Http, store: &Mutex<Store>, calendar_id: i64, url: &str) -> Result<Moved> {
    let mut moved = Moved::default();
    let now = chrono::Utc::now().timestamp();
    // 1. Eigene Änderungen hinbringen.
    let dirty: Vec<(i64, bool, String, String)> = {
        let s = lock(store);
        let mut st = s.conn.prepare(
            "SELECT id, deleted, href, etag FROM events WHERE calendar_id=?1 AND dirty=1 AND override_of=''",
        )?;
        let rows = st.query_map([calendar_id], |r| {
            Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?))
        })?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    for (id, deleted, href, etag) in dirty {
        if deleted {
            if !href.is_empty() {
                let reply = http.send("DELETE", &resolve(url, &href), &[], None)?;
                if !reply.ok() && reply.status != 404 && reply.status != 412 {
                    continue; // beim nächsten Mal noch einmal versuchen
                }
            }
            let s = lock(store);
            s.conn.execute(
                "DELETE FROM events WHERE calendar_id=?1 AND (id=?2 OR (href=?3 AND ?3<>''))",
                params![calendar_id, id, href],
            )?;
            moved.pushed += 1;
            continue;
        }
        let (body, uid) = {
            let s = lock(store);
            // Gelöschte sieht `get` nicht, deshalb hier direkt.
            let st = calendar::get(&s, id)?;
            let singles = calendar::overrides_of(&s, &st)?;
            let mine = calendar::is_own(&st.ev, &s.own_addresses()?);
            (
                calendar::ics_for_server(&st, &singles, mine, now),
                st.ev.uid.clone(),
            )
        };
        match upload(
            http,
            url,
            &href,
            &etag,
            &uid,
            "text/calendar; charset=utf-8",
            "ics",
            &body,
        )? {
            Some((new_href, new_etag)) => {
                // Die Einzeltermine der Serie liegen in derselben Datei.
                lock(store).conn.execute(
                    "UPDATE events SET href=?2, etag=?3, dirty=0
                     WHERE id=?1 OR (calendar_id=?4 AND override_of=?5 AND override_of<>'')",
                    params![id, new_href, new_etag, calendar_id, uid],
                )?;
                moved.pushed += 1;
            }
            None => {
                // Konflikt: Der Server gewinnt, der Eintrag wird unten neu geholt.
                lock(store)
                    .conn
                    .execute("UPDATE events SET etag='', dirty=0 WHERE id=?1", [id])?;
            }
        }
    }
    // 2. Was hat der Server, was haben wir?
    let mut remote = listing(http, url)?;
    if remote.is_empty() {
        // Manche Server (Google) zählen die Termine bei PROPFIND nicht auf; dann über die Kalenderabfrage.
        if let Ok(found) = listing_by_query(http, url) {
            remote = found;
        }
    }
    let local: Vec<(String, String)> = {
        let s = lock(store);
        let mut st = s.conn.prepare(
            "SELECT DISTINCT href, etag FROM events WHERE calendar_id=?1 AND dirty=0 AND deleted=0",
        )?;
        let rows = st.query_map([calendar_id], |r| Ok((r.get(0)?, r.get(1)?)))?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    let mut known: HashMap<&str, &str> = HashMap::new();
    for (href, etag) in &local {
        if href.is_empty() || !remote.keys().any(|r| same_path(r, href)) {
            // Auf dem Server gelöscht (oder nie dort angekommen und nicht mehr als Änderung vorgemerkt).
            let s = lock(store);
            moved.removed += s.conn.execute(
                "DELETE FROM events WHERE calendar_id=?1 AND href=?2 AND dirty=0",
                params![calendar_id, href],
            )? as u32;
        } else {
            known.insert(href.as_str(), etag.as_str());
        }
    }
    let wanted: Vec<String> = remote
        .iter()
        .filter(|(href, etag)| {
            let have = known
                .iter()
                .find(|(h, _)| same_path(h, href))
                .map(|(_, e)| *e);
            have != Some(etag.as_str()) || etag.is_empty()
        })
        .map(|(href, _)| href.clone())
        .collect();
    // 3. Neues und Geändertes holen.
    for (href, etag, text) in fetch(http, url, &wanted, true)? {
        let etag = if etag.is_empty() {
            remote.get(&href).cloned().unwrap_or_default()
        } else {
            etag
        };
        let events = calendar::parse_ics(&text).events;
        let s = lock(store);
        let mut kept: Vec<i64> = vec![];
        for ev in &events {
            kept.push(calendar::put_from_server(
                &s,
                calendar_id,
                ev,
                &href,
                &etag,
                &text,
            )?);
        }
        // Was unter diesem Pfad lag und jetzt nicht mehr dazugehört (eine entfernte Ausnahme), fällt weg.
        let ids = kept
            .iter()
            .map(|i| i.to_string())
            .collect::<Vec<_>>()
            .join(",");
        s.conn.execute(
            &format!(
                "DELETE FROM events WHERE calendar_id=?1 AND href=?2 AND dirty=0 AND id NOT IN ({})",
                if ids.is_empty() { "0" } else { &ids }
            ),
            params![calendar_id, href],
        )?;
        moved.pulled += 1;
    }
    Ok(moved)
}

fn sync_book(http: &Http, store: &Mutex<Store>, book_id: i64, url: &str) -> Result<Moved> {
    let mut moved = Moved::default();
    let dirty: Vec<(i64, bool, String, String, String, String)> = {
        let s = lock(store);
        let mut st = s.conn.prepare(
            "SELECT id, deleted, href, etag, uid, raw FROM contacts WHERE book_id=?1 AND dirty=1",
        )?;
        let rows = st.query_map([book_id], |r| {
            Ok((
                r.get(0)?,
                r.get(1)?,
                r.get(2)?,
                r.get(3)?,
                r.get(4)?,
                r.get(5)?,
            ))
        })?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    for (id, deleted, href, etag, uid, raw) in dirty {
        if deleted {
            if !href.is_empty() {
                let reply = http.send("DELETE", &resolve(url, &href), &[], None)?;
                if !reply.ok() && reply.status != 404 && reply.status != 412 {
                    continue;
                }
            }
            lock(store)
                .conn
                .execute("DELETE FROM contacts WHERE id=?1", [id])?;
            moved.pushed += 1;
            continue;
        }
        match upload(
            http,
            url,
            &href,
            &etag,
            &uid,
            "text/vcard; charset=utf-8",
            "vcf",
            &raw,
        )? {
            Some((new_href, new_etag)) => {
                lock(store).conn.execute(
                    "UPDATE contacts SET href=?2, etag=?3, dirty=0 WHERE id=?1",
                    params![id, new_href, new_etag],
                )?;
                moved.pushed += 1;
            }
            None => {
                lock(store)
                    .conn
                    .execute("UPDATE contacts SET etag='', dirty=0 WHERE id=?1", [id])?;
            }
        }
    }
    let remote = listing(http, url)?;
    let local: Vec<(i64, String, String)> = {
        let s = lock(store);
        let mut st = s.conn.prepare(
            "SELECT id, href, etag FROM contacts WHERE book_id=?1 AND dirty=0 AND deleted=0",
        )?;
        let rows = st.query_map([book_id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    let mut known: Vec<(&str, &str)> = vec![];
    for (id, href, etag) in &local {
        if href.is_empty() || !remote.keys().any(|r| same_path(r, href)) {
            lock(store)
                .conn
                .execute("DELETE FROM contacts WHERE id=?1", [id])?;
            moved.removed += 1;
        } else {
            known.push((href.as_str(), etag.as_str()));
        }
    }
    let wanted: Vec<String> = remote
        .iter()
        .filter(|(href, etag)| {
            let have = known
                .iter()
                .find(|(h, _)| same_path(h, href))
                .map(|(_, e)| *e);
            have != Some(etag.as_str()) || etag.is_empty()
        })
        .map(|(href, _)| href.clone())
        .collect();
    for (href, etag, text) in fetch(http, url, &wanted, false)? {
        let etag = if etag.is_empty() {
            remote.get(&href).cloned().unwrap_or_default()
        } else {
            etag
        };
        let Some(mut card) = contacts::parse_vcards(&text).into_iter().next() else {
            continue;
        };
        if card.uid.is_empty() {
            card.uid = href.clone();
        }
        let s = lock(store);
        // Derselbe Pfad mit neuer Kennung: der alte Eintrag weicht.
        s.conn.execute(
            "DELETE FROM contacts WHERE book_id=?1 AND href=?2 AND uid<>?3 AND dirty=0",
            params![book_id, href, card.uid],
        )?;
        contacts::put(&s, book_id, &card, &text, &href, &etag, false)?;
        moved.pulled += 1;
    }
    Ok(moved)
}

// ---------- Verbindungen ----------

/// Schlüssel im Schlüsselbund: Verbindungen teilen sich den Speicher mit den Konten, mit negativer Nummer.
fn secret_id(source_id: i64) -> i64 {
    -source_id
}

struct Source {
    id: i64,
    name: String,
    url: String,
    username: String,
    /// Mailkonto, dessen Anmeldung diese Verbindung benutzt. 0 = eigene Anmeldung mit Passwort.
    account_id: i64,
    last_sync: i64,
    last_error: String,
}

/// Eine Verbindung kann mehrere Startadressen haben (Google trennt Kalender und Kontakte).
fn roots(url: &str) -> Vec<String> {
    url.split_whitespace().map(str::to_string).collect()
}

/// Sucht unter allen Startadressen und legt die Funde zusammen.
fn discover_all(http: &Http, url: &str) -> Result<Found> {
    let mut all = Found::default();
    for root in roots(url) {
        let found = discover(http, &root)?;
        all.calendars.extend(found.calendars);
        all.books.extend(found.books);
    }
    Ok(all)
}

/// Wo Google Kalender und Kontakte eines Kontos anbietet.
pub(crate) fn google_roots(email: &str) -> [String; 2] {
    let email = email.trim();
    [
        format!("https://apidata.googleusercontent.com/caldav/v2/{email}/user"),
        format!("https://www.googleapis.com/carddav/v1/principals/{email}/"),
    ]
}

/// Womit sich die Verbindung ausweist: eigenes Passwort oder die Anmeldung des Mailkontos.
fn auth_of(store: &Mutex<Store>, source: &Source) -> Result<Auth> {
    if source.account_id == 0 {
        let password = crate::secrets::password(&lock(store), secret_id(source.id))?;
        // Google-Kalender ohne Mailkonto: statt eines Passworts liegt die dauerhafte Anmeldung dort.
        if crate::oauth::unpack_secret(&password).is_some() {
            let scope = lock(store).scope();
            return Ok(
                match crate::oauth::credential(store, &scope, secret_id(source.id), &crate::oauth::endpoints)? {
                    crate::oauth::Credential::Password(p) => Auth::Basic(source.username.clone(), p),
                    crate::oauth::Credential::Bearer(token) => Auth::Bearer(token),
                },
            );
        }
        return Ok(Auth::Basic(source.username.clone(), password));
    }
    let scope = lock(store).scope();
    Ok(
        match crate::oauth::credential(store, &scope, source.account_id, &crate::oauth::endpoints)?
        {
            crate::oauth::Credential::Password(p) => Auth::Basic(source.username.clone(), p),
            crate::oauth::Credential::Bearer(token) => Auth::Bearer(token),
        },
    )
}

/// Lehnt der Anbieter ab, fehlt bei einem Konto mit moderner Anmeldung meist die Erlaubnis für den Kalender.
fn explain(source: &Source, error: Mail42Error) -> Mail42Error {
    match error {
        Mail42Error::Authentication(_) if source.account_id != 0 => Mail42Error::Authentication(
            "Der Anbieter erlaubt Mail42 den Zugriff auf Kalender und Kontakte noch nicht. Bitte das Konto in den Einstellungen neu anmelden und dabei den Zugriff auf Kalender und Kontakte bestätigen.".into(),
        ),
        other => other,
    }
}

fn sources(s: &Store) -> Result<Vec<Source>> {
    let mut st = s.conn.prepare(
        "SELECT id, name, url, username, account_id, last_sync, last_error FROM dav_sources ORDER BY id",
    )?;
    let rows = st.query_map([], |r| {
        Ok(Source {
            id: r.get(0)?,
            name: r.get(1)?,
            url: r.get(2)?,
            username: r.get(3)?,
            account_id: r.get(4)?,
            last_sync: r.get(5)?,
            last_error: r.get(6)?,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

pub(crate) fn connections(s: &Store) -> Result<Vec<DavConnection>> {
    let now = chrono::Local::now();
    sources(s)?
        .into_iter()
        .map(|src| {
            let count = |table: &str| -> rusqlite::Result<u32> {
                s.conn.query_row(
                    &format!("SELECT COUNT(*) FROM {table} WHERE source_id=?1"),
                    [src.id],
                    |r| r.get(0),
                )
            };
            Ok(DavConnection {
                id: src.id,
                calendars: count("calendars")?,
                address_books: count("address_books")?,
                last_sync_label: if src.last_sync > 0 {
                    format!(
                        "Abgeglichen {}",
                        crate::format::relative(src.last_sync, now)
                    )
                } else {
                    "Noch nicht abgeglichen".into()
                },
                name: src.name,
                url: src.url,
                username: src.username,
                account_id: src.account_id,
                error: src.last_error,
            })
        })
        .collect()
}

/// Gleicht die Liste der Kalender und Adressbücher mit dem ab, was der Server jetzt anbietet.
/// Ist das der Google-Hauptkalender dieses Kontos (…/caldav/v2/<adresse>/events/)?
/// gmail.com und googlemail.com gelten als dieselbe Adresse.
fn google_primary(url: &str, email: &str) -> bool {
    let Some(rest) = url.split("googleusercontent.com/caldav/v2/").nth(1) else {
        return false;
    };
    let mut parts = rest.split('/');
    let user = crate::oauth::url_decode(parts.next().unwrap_or("")).to_lowercase();
    let norm = |a: &str| a.trim().to_lowercase().replace("@googlemail.com", "@gmail.com");
    parts.next() == Some("events") && !email.trim().is_empty() && norm(&user) == norm(email)
}

fn reconcile(s: &Store, source_id: i64, found: &Found) -> Result<()> {
    let existing = |table: &str| -> Result<Vec<(i64, String)>> {
        let mut st = s
            .conn
            .prepare(&format!("SELECT id, url FROM {table} WHERE source_id=?1"))?;
        let rows = st.query_map([source_id], |r| Ok((r.get(0)?, r.get(1)?)))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    };
    let used: u32 = s
        .conn
        .query_row("SELECT COUNT(*) FROM calendars", [], |r| r.get(0))?;
    let have = existing("calendars")?;
    // Google bringt oft viele Kalender mit (Feiertage, Geburtstage, geteilte). Neue sind dort
    // erst einmal ausgeblendet, nur der Hauptkalender nicht; der Nutzer wählt selbst (Kai).
    let username: String = s
        .conn
        .query_row("SELECT username FROM dav_sources WHERE id=?1", [source_id], |r| r.get(0))
        .unwrap_or_default();
    let primary = |url: &str| google_primary(url, &username);
    let pick = found.calendars.iter().any(|c| primary(&c.url));
    for (n, c) in found.calendars.iter().enumerate() {
        match have.iter().find(|(_, url)| same_path(url, &c.url)) {
            Some((id, _)) => {
                s.conn.execute(
                    "UPDATE calendars SET name=?2 WHERE id=?1",
                    params![id, c.name],
                )?;
            }
            None => {
                let color = if c.color.is_empty() {
                    calendar::COLORS[(used as usize + n) % calendar::COLORS.len()]
                } else {
                    c.color.as_str()
                };
                let id = calendar::add_calendar(s, source_id, &c.name, color, &c.url)?;
                if pick && !primary(&c.url) {
                    calendar::set_visible(s, id, false)?;
                }
            }
        }
    }
    for (id, url) in &have {
        if !found.calendars.iter().any(|c| same_path(&c.url, url)) {
            s.conn.execute("DELETE FROM calendars WHERE id=?1", [id])?;
        }
    }
    let have = existing("address_books")?;
    for b in &found.books {
        match have.iter().find(|(_, url)| same_path(url, &b.url)) {
            Some((id, _)) => {
                s.conn.execute(
                    "UPDATE address_books SET name=?2 WHERE id=?1",
                    params![id, b.name],
                )?;
            }
            None => {
                contacts::add_book(s, source_id, &b.name, &b.url)?;
            }
        }
    }
    for (id, url) in &have {
        if !found.books.iter().any(|b| same_path(&b.url, url)) {
            s.conn
                .execute("DELETE FROM address_books WHERE id=?1", [id])?;
        }
    }
    Ok(())
}

/// Legt eine Verbindung an: prüft die Anmeldung, sucht Kalender und Adressbücher und holt alles einmal.
pub(crate) fn add(store: &Mutex<Store>, url: &str, username: &str, password: &str) -> Result<i64> {
    let url = with_scheme(url);
    if origin(&url).len() <= "https://".len() {
        return Err(Mail42Error::InvalidInput(
            "Bitte die Adresse des Servers eintragen.".into(),
        ));
    }
    let http = Http::new(Auth::Basic(username.trim().into(), password.into()))?;
    let found = discover(&http, &url)?;
    if found.calendars.is_empty() && found.books.is_empty() {
        return Err(Mail42Error::NotFound(
            "Unter dieser Adresse gibt es weder Kalender noch Adressbücher.".into(),
        ));
    }
    let id = {
        let s = lock(store);
        let host = origin(&url)
            .split("://")
            .nth(1)
            .unwrap_or("Server")
            .to_string();
        s.conn.execute(
            "INSERT INTO dav_sources (name, url, username) VALUES (?1, ?2, ?3)",
            params![host, url, username.trim()],
        )?;
        let id = s.conn.last_insert_rowid();
        crate::secrets::set_password(&s, secret_id(id), password)?;
        reconcile(&s, id, &found)?;
        id
    };
    // Der erste Abgleich darf scheitern, ohne dass die Verbindung verloren geht: Der Fehler steht dann an ihr.
    let _ = sync(store, id);
    Ok(id)
}

/// Verbindet Google-Kalender und -Kontakte ohne Mailkonto (Kai 13.12.2026). `secret` ist die gepackte
/// dauerhafte Anmeldung aus dem Browser; sie liegt wie ein Passwort an der Verbindung.
pub(crate) fn add_google(store: &Mutex<Store>, email: &str, secret: &str) -> Result<i64> {
    let email = email.trim();
    let existing: Option<i64> = sources(&lock(store))?
        .into_iter()
        .find(|x| x.account_id == 0 && x.username.eq_ignore_ascii_case(email) && x.url.contains("googleapis.com"))
        .map(|x| x.id);
    if let Some(id) = existing {
        crate::secrets::set_password(&lock(store), secret_id(id), secret)?;
        sync(store, id)?;
        return Ok(id);
    }
    let id = {
        let s = lock(store);
        s.conn.execute(
            "INSERT INTO dav_sources (name, url, username) VALUES (?1, ?2, ?3)",
            params![format!("Google ({email})"), google_roots(email).join(" "), email],
        )?;
        let id = s.conn.last_insert_rowid();
        if let Err(e) = crate::secrets::set_password(&s, secret_id(id), secret) {
            let _ = remove(&s, id);
            return Err(e);
        }
        id
    };
    if let Err(e) = sync(store, id) {
        let _ = remove(&lock(store), id);
        return Err(e);
    }
    Ok(id)
}

/// Die Verbindung, die über die Anmeldung dieses Mailkontos läuft.
pub(crate) fn of_account(s: &Store, account_id: i64) -> Result<Option<i64>> {
    Ok(sources(s)?
        .into_iter()
        .find(|x| account_id != 0 && x.account_id == account_id)
        .map(|x| x.id))
}

/// Verbindet Kalender und Kontakte eines Mailkontos. Angemeldet wird mit der Anmeldung des Kontos,
/// es wird kein zweites Passwort gespeichert. Startadressen, die der Anbieter nicht freigibt, bleiben weg.
pub(crate) fn add_for_account(
    store: &Mutex<Store>,
    account_id: i64,
    name: &str,
    username: &str,
    urls: &[String],
) -> Result<i64> {
    // Erst nachsehen und die Sperre loslassen, dann abgleichen: Der Abgleich sperrt selbst.
    let existing = of_account(&lock(store), account_id)?;
    if let Some(id) = existing {
        sync(store, id)?;
        return Ok(id);
    }
    let probe = Source {
        id: 0,
        name: name.to_string(),
        url: String::new(),
        username: username.to_string(),
        account_id,
        last_sync: 0,
        last_error: String::new(),
    };
    let http = Http::new(auth_of(store, &probe)?)?;
    let mut usable = vec![];
    let mut all = Found::default();
    let mut first_error = None;
    for url in urls {
        match discover(&http, url) {
            Ok(found) if !found.calendars.is_empty() || !found.books.is_empty() => {
                usable.push(url.clone());
                all.calendars.extend(found.calendars);
                all.books.extend(found.books);
            }
            Ok(_) => {}
            Err(e) => {
                first_error.get_or_insert(explain(&probe, e));
            }
        }
    }
    if usable.is_empty() {
        return Err(first_error.unwrap_or_else(|| {
            Mail42Error::NotFound(
                "Zu diesem Konto gibt es weder Kalender noch Adressbücher.".into(),
            )
        }));
    }
    let id = {
        let s = lock(store);
        s.conn.execute(
            "INSERT INTO dav_sources (name, url, username, account_id) VALUES (?1, ?2, ?3, ?4)",
            params![name, usable.join(" "), username, account_id],
        )?;
        let id = s.conn.last_insert_rowid();
        reconcile(&s, id, &all)?;
        id
    };
    let _ = sync(store, id);
    Ok(id)
}

pub(crate) fn remove(s: &Store, id: i64) -> Result<()> {
    s.conn
        .execute("DELETE FROM calendars WHERE source_id=?1", [id])?;
    s.conn
        .execute("DELETE FROM address_books WHERE source_id=?1", [id])?;
    s.conn
        .execute("DELETE FROM dav_sources WHERE id=?1", [id])?;
    crate::secrets::delete_password(s, secret_id(id));
    Ok(())
}

/// Gleicht eine Verbindung ab. Der Fehler steht danach auch an der Verbindung.
pub(crate) fn sync(store: &Mutex<Store>, id: i64) -> Result<Moved> {
    let result = sync_inner(store, id);
    let s = lock(store);
    match &result {
        Ok(_) => s.conn.execute(
            "UPDATE dav_sources SET last_sync=?2, last_error='' WHERE id=?1",
            params![id, chrono::Utc::now().timestamp()],
        )?,
        Err(e) => s.conn.execute(
            "UPDATE dav_sources SET last_error=?2 WHERE id=?1",
            params![id, e.to_string()],
        )?,
    };
    result
}

fn sync_inner(store: &Mutex<Store>, id: i64) -> Result<Moved> {
    let source = sources(&lock(store))?
        .into_iter()
        .find(|x| x.id == id)
        .ok_or_else(|| Mail42Error::NotFound("Diese Verbindung gibt es nicht mehr.".into()))?;
    if let Some(link) = source.url.strip_prefix(ICS_MARK) {
        return sync_subscription(store, id, link);
    }
    let mut source = source;
    // Google-Verbindungen fragen immer Kalender UND Kontakte ab. Ältere Versionen haben eine Adresse
    // weggelassen, wenn sie dort beim ersten Mal nichts fanden; dann kam nie wieder ein Kalender.
    // (auch Google ohne Mailkonto, Kai 13.12.2026)
    if (source.url.contains("googleapis.com") || source.url.contains("googleusercontent.com"))
    {
        let mut urls: Vec<String> = source.url.split_whitespace().map(str::to_string).collect();
        for root in google_roots(&source.username) {
            if !urls.iter().any(|u| same_path(u, &root)) {
                urls.push(root);
            }
        }
        let joined = urls.join(" ");
        if joined != source.url {
            lock(store)
                .conn
                .execute("UPDATE dav_sources SET url=?2 WHERE id=?1", params![id, joined])?;
            source.url = joined;
        }
    }
    let http = Http::new(auth_of(store, &source)?)?;
    let found = discover_all(&http, &source.url).map_err(|e| explain(&source, e))?;
    let (calendars, books): (Vec<(i64, String)>, Vec<(i64, String)>) = {
        let s = lock(store);
        reconcile(&s, id, &found)?;
        let list = |table: &str| -> Result<Vec<(i64, String)>> {
            let mut st = s
                .conn
                .prepare(&format!("SELECT id, url FROM {table} WHERE source_id=?1"))?;
            let rows = st.query_map([id], |r| Ok((r.get(0)?, r.get(1)?)))?;
            Ok(rows.collect::<rusqlite::Result<_>>()?)
        };
        (list("calendars")?, list("address_books")?)
    };
    let mut moved = Moved::default();
    for (calendar_id, url) in calendars {
        moved += sync_calendar(&http, store, calendar_id, &url)?;
    }
    for (book_id, url) in books {
        moved += sync_book(&http, store, book_id, &url)?;
    }
    Ok(moved)
}

/// Kalender-Abos (ICS-Link, webcal) stehen als Verbindung mit dieser Vorsilbe vor dem Link.
pub(crate) const ICS_MARK: &str = "ics:";

/// webcal://… und Adressen ohne Schema werden zu https://…
fn subscription_link(url: &str) -> String {
    let url = url.trim();
    let url = url
        .strip_prefix("webcals://")
        .or_else(|| url.strip_prefix("webcal://"))
        .map(|rest| format!("https://{rest}"))
        .unwrap_or_else(|| url.to_string());
    with_scheme(&url)
}

/// Holt den Inhalt eines Kalender-Links und prüft, dass es wirklich ein Kalender ist.
fn get_ics(link: &str) -> Result<String> {
    let reply = Http::new(Auth::None)?.send("GET", link, &[("Accept", "text/calendar, */*")], None)?;
    if !reply.ok() {
        return Err(Mail42Error::Connection(format!(
            "{} antwortet mit Fehler {} auf den Kalender-Link.",
            origin(link),
            reply.status
        )));
    }
    if !reply.body.contains("BEGIN:VCALENDAR") {
        return Err(Mail42Error::InvalidInput(
            "Unter diesem Link liegt kein Kalender (ICS).".into(),
        ));
    }
    Ok(reply.body)
}

/// Ersetzt alle Termine des Abo-Kalenders durch den Inhalt des Links. Abos sind nur zum Ansehen.
fn apply_ics(s: &Store, calendar_id: i64, text: &str) -> Result<Moved> {
    let mut moved = Moved::default();
    moved.removed += s.conn.execute(
        "DELETE FROM events WHERE calendar_id=?1",
        [calendar_id],
    )? as u32;
    for ev in &calendar::parse_ics(text).events {
        let href = format!("{ICS_MARK}{}", ev.uid);
        calendar::put_from_server(s, calendar_id, ev, &href, "", "")?;
        moved.pulled += 1;
    }
    Ok(moved)
}

/// Legt ein Kalender-Abo an (z. B. Feiertage, Schulferien, geteilter Link aus Google oder Outlook).
pub(crate) fn add_subscription(store: &Mutex<Store>, url: &str, name: &str) -> Result<i64> {
    let link = subscription_link(url);
    if origin(&link).len() <= "https://".len() {
        return Err(Mail42Error::InvalidInput("Bitte den Link zum Kalender eintragen.".into()));
    }
    let text = get_ics(&link)?;
    let name = if name.trim().is_empty() {
        text.lines()
            .find_map(|l| l.strip_prefix("X-WR-CALNAME:"))
            .map(|n| n.trim().to_string())
            .filter(|n| !n.is_empty())
            .unwrap_or_else(|| origin(&link).split("://").nth(1).unwrap_or("Abo").to_string())
    } else {
        name.trim().to_string()
    };
    let s = lock(store);
    s.conn.execute(
        "INSERT INTO dav_sources (name, url, username) VALUES (?1, ?2, '')",
        params![name, format!("{ICS_MARK}{link}")],
    )?;
    let id = s.conn.last_insert_rowid();
    let used: u32 = s.conn.query_row("SELECT COUNT(*) FROM calendars", [], |r| r.get(0))?;
    let color = calendar::COLORS[used as usize % calendar::COLORS.len()];
    let cal = calendar::add_calendar(&s, id, &name, color, &link)?;
    apply_ics(&s, cal, &text)?;
    s.conn.execute(
        "UPDATE dav_sources SET last_sync=?2 WHERE id=?1",
        params![id, chrono::Utc::now().timestamp()],
    )?;
    Ok(id)
}

fn sync_subscription(store: &Mutex<Store>, id: i64, link: &str) -> Result<Moved> {
    let text = get_ics(link)?;
    let s = lock(store);
    let cal: Option<i64> = s
        .conn
        .query_row("SELECT id FROM calendars WHERE source_id=?1", [id], |r| r.get(0))
        .ok();
    let cal = match cal {
        Some(c) => c,
        None => {
            let name: String =
                s.conn.query_row("SELECT name FROM dav_sources WHERE id=?1", [id], |r| r.get(0))?;
            calendar::add_calendar(&s, id, &name, calendar::COLORS[0], link)?
        }
    };
    apply_ics(&s, cal, &text)
}

/// Gleicht alle Verbindungen ab. Gibt je gescheiterter Verbindung einen Satz zurück.
pub(crate) fn sync_all(store: &Mutex<Store>) -> (Moved, Vec<String>) {
    let list = match sources(&lock(store)) {
        Ok(l) => l,
        Err(e) => return (Moved::default(), vec![e.to_string()]),
    };
    let mut moved = Moved::default();
    let mut errors = vec![];
    for source in list {
        match sync(store, source.id) {
            Ok(m) => moved += m,
            Err(e) => errors.push(format!("Kalender und Kontakte von {}: {e}", source.name)),
        }
    }
    (moved, errors)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn calendar_subscription_by_link() {
        let (url, seen) = fake_dav(
            200,
            "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nX-WR-CALNAME:Feiertage\r\nBEGIN:VEVENT\r\nUID:a1\r\nDTSTART;VALUE=DATE:20261225\r\nDTEND;VALUE=DATE:20261226\r\nSUMMARY:Weihnachten\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n",
        );
        let dir = tempfile::tempdir().unwrap();
        let store = Mutex::new(Store::open(&dir.path().join("a.db")).unwrap());
        let link = url.replace("http://", "webcal://") + "/feiertage.ics";
        // webcal wird zu https; der nachgebaute Server spricht nur http, also direkt mit http testen.
        assert!(subscription_link(&link).starts_with("https://"));
        let id = add_subscription(&store, &format!("{url}/feiertage.ics"), "").unwrap();
        let count = |s: &Store| -> i64 {
            s.conn.query_row(
                "SELECT COUNT(*) FROM events e JOIN calendars c ON c.id=e.calendar_id WHERE c.source_id=?1",
                [id],
                |r| r.get(0),
            ).unwrap()
        };
        assert_eq!(count(&lock(&store)), 1);
        let name: String = lock(&store).conn.query_row("SELECT name FROM dav_sources WHERE id=?1", [id], |r| r.get(0)).unwrap();
        assert_eq!(name, "Feiertage");
        sync(&store, id).unwrap();
        assert_eq!(count(&lock(&store)), 1);
        assert!(seen.lock().unwrap().is_empty(), "Abos schicken keine Anmeldung mit");
    }

    #[test]
    fn google_primary_calendar_is_recognised() {
        let e = "kai@googlemail.com";
        assert!(google_primary("https://apidata.googleusercontent.com/caldav/v2/kai%40gmail.com/events/", e));
        assert!(google_primary("https://apidata.googleusercontent.com/caldav/v2/kai@googlemail.com/events/", e));
        assert!(!google_primary("https://apidata.googleusercontent.com/caldav/v2/de.german%23holiday%40group.v.calendar.google.com/events/", e));
        assert!(!google_primary("https://dav.example/cal/kai/", e));
    }

    /// Ein nachgebauter Server: antwortet auf alles gleich und merkt sich, womit sich Mail42 ausgewiesen hat.
    fn fake_dav(status: u16, body: &'static str) -> (String, Arc<Mutex<Vec<String>>>) {
        use std::io::{BufRead, BufReader, Read, Write};
        let listener = std::net::TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let url = format!("http://127.0.0.1:{}", listener.local_addr().unwrap().port());
        let seen = Arc::new(Mutex::new(vec![]));
        let seen2 = seen.clone();
        std::thread::spawn(move || {
            while let Ok((stream, _)) = listener.accept() {
                let mut reader = BufReader::new(stream);
                let mut length = 0usize;
                loop {
                    let mut line = String::new();
                    if reader.read_line(&mut line).unwrap_or(0) == 0 || line == "\r\n" {
                        break;
                    }
                    let lower = line.to_lowercase();
                    if let Some(v) = lower.strip_prefix("content-length:") {
                        length = v.trim().parse().unwrap_or(0);
                    }
                    if lower.starts_with("authorization:") {
                        seen2.lock().unwrap().push(line.trim().to_string());
                    }
                }
                let mut rest = vec![0u8; length];
                let _ = reader.read_exact(&mut rest);
                let mut stream = reader.into_inner();
                let _ = stream.write_all(
                    format!(
                        "HTTP/1.1 {status} X\r\nContent-Type: application/xml\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                        body.len()
                    )
                    .as_bytes(),
                );
            }
        });
        (url, seen)
    }

    /// Ein Konto mit moderner Anmeldung, dessen kurzlebiger Schlüssel schon vorliegt.
    fn signed_in(store: &Mutex<Store>, account_id: i64) {
        let s = lock(store);
        crate::secrets::set_password(
            &s,
            account_id,
            &crate::oauth::pack_secret(crate::model::OAuthProvider::Google, "dauer"),
        )
        .unwrap();
        crate::oauth::remember(
            &s.scope(),
            account_id,
            &crate::oauth::Tokens {
                access: "kurz-42".into(),
                refresh: None,
                expires_in: 3600,
            },
        );
    }

    #[test]
    fn an_account_connection_uses_the_sign_in_of_the_mail_account() {
        let (url, seen) = fake_dav(
            207,
            r#"<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav">
 <d:response>
  <d:href>/kal/arbeit/</d:href>
  <d:propstat><d:prop>
   <d:resourcetype><d:collection/><cal:calendar/></d:resourcetype>
   <d:displayname>Arbeit</d:displayname>
  </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
 </d:response>
</d:multistatus>"#,
        );
        let dir = tempfile::tempdir().unwrap();
        let store = Mutex::new(Store::open(&dir.path().join("a.db")).unwrap());
        let account = 990_301;
        signed_in(&store, account);
        // Die zweite Startadresse ist nicht erreichbar: Sie bleibt weg, die erste reicht.
        let urls = [
            format!("{url}/kal/"),
            "http://127.0.0.1:9/kontakte/".to_string(),
        ];
        let id = add_for_account(
            &store,
            account,
            "Google (kai@test.example)",
            "kai@test.example",
            &urls,
        )
        .unwrap();
        {
            let s = lock(&store);
            let list = connections(&s).unwrap();
            assert_eq!(list.len(), 1);
            assert_eq!(list[0].account_id, account);
            assert_eq!(list[0].calendars, 1);
            assert_eq!(list[0].url, format!("{url}/kal/"));
            assert_eq!(of_account(&s, account).unwrap(), Some(id));
            assert_eq!(of_account(&s, 0).unwrap(), None);
            // Für diese Verbindung liegt kein eigenes Passwort im Schlüsselbund.
            assert!(crate::secrets::password(&s, secret_id(id)).is_err());
        }
        let seen = seen.lock().unwrap().clone();
        assert!(!seen.is_empty());
        assert!(
            seen.iter().all(|a| a.ends_with("Bearer kurz-42")),
            "{seen:?}"
        );
        // Ein zweites Verbinden legt nichts doppelt an.
        let _ = add_for_account(&store, account, "x", "x", &urls);
        assert_eq!(connections(&lock(&store)).unwrap().len(), 1);
        crate::oauth::forget(&lock(&store).scope(), account);
    }

    #[test]
    fn a_refused_account_connection_says_what_to_do() {
        let (url, _) = fake_dav(403, "");
        let dir = tempfile::tempdir().unwrap();
        let store = Mutex::new(Store::open(&dir.path().join("a.db")).unwrap());
        let account = 990_302;
        signed_in(&store, account);
        let error = add_for_account(
            &store,
            account,
            "Google",
            "kai@test.example",
            &[format!("{url}/kal/")],
        )
        .unwrap_err()
        .to_string();
        assert!(error.contains("neu anmelden"), "{error}");
        assert!(connections(&lock(&store)).unwrap().is_empty());
        crate::oauth::forget(&lock(&store).scope(), account);
    }

    #[test]
    fn google_keeps_calendars_and_contacts_at_two_addresses() {
        let [calendars, contacts] = google_roots(" kai@test.example ");
        assert_eq!(
            calendars,
            "https://apidata.googleusercontent.com/caldav/v2/kai@test.example/user"
        );
        assert_eq!(
            contacts,
            "https://www.googleapis.com/carddav/v1/principals/kai@test.example/"
        );
        assert_eq!(roots(&format!("{calendars} {contacts}")).len(), 2);
    }

    #[test]
    fn reads_a_multistatus_answer() {
        let body = r#"<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/">
 <d:response>
  <d:href>/dav/kai/arbeit/</d:href>
  <d:propstat>
   <d:prop>
    <d:resourcetype><d:collection/><cal:calendar/></d:resourcetype>
    <d:displayname>Arbeit &amp; Termine</d:displayname>
    <x1:calendar-color xmlns:x1="http://apple.com/ns/ical/">#FF2968FF</x1:calendar-color>
    <cal:supported-calendar-component-set><cal:comp name="VEVENT"/><cal:comp name='VTODO' /></cal:supported-calendar-component-set>
   </d:prop>
   <d:status>HTTP/1.1 200 OK</d:status>
  </d:propstat>
  <d:propstat><d:prop><cs:getctag/></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>
 </d:response>
 <d:response>
  <d:href>/dav/kai/arbeit/a%40b.ics</d:href>
  <d:propstat><d:prop><d:getetag>"abc"</d:getetag>
   <cal:calendar-data><![CDATA[BEGIN:VCALENDAR
SUMMARY:A < B
END:VCALENDAR]]></cal:calendar-data></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
 </d:response>
</d:multistatus>"#;
        let list = multistatus(body);
        assert_eq!(list.len(), 2);
        assert_eq!(list[0].href, "/dav/kai/arbeit/");
        let kind = list[0].props.child("resourcetype").unwrap();
        assert!(kind.child("calendar").is_some());
        assert_eq!(
            list[0].props.child("displayname").unwrap().text,
            "Arbeit & Termine"
        );
        assert!(
            list[0].props.child("getctag").is_none(),
            "404-Teil zählt nicht"
        );
        let comps: Vec<&str> = list[0]
            .props
            .child("supported-calendar-component-set")
            .unwrap()
            .children
            .iter()
            .filter_map(|c| c.attr("name"))
            .collect();
        assert_eq!(comps, vec!["VEVENT", "VTODO"]);
        assert_eq!(list[1].props.child("getetag").unwrap().text, "\"abc\"");
        assert!(list[1]
            .props
            .child("calendar-data")
            .unwrap()
            .text
            .contains("SUMMARY:A < B"));
    }

    #[test]
    fn addresses_are_resolved_and_compared() {
        assert_eq!(
            origin("https://cloud.example.org:8443/dav/x"),
            "https://cloud.example.org:8443"
        );
        assert_eq!(path_of("https://cloud.example.org"), "/");
        assert_eq!(
            resolve("https://a.example/dav/kai/", "/dav/kai/cal/"),
            "https://a.example/dav/kai/cal/"
        );
        assert_eq!(
            resolve("https://a.example/dav/kai/", "cal/x.ics"),
            "https://a.example/dav/kai/cal/x.ics"
        );
        assert_eq!(resolve("https://a.example", "x"), "https://a.example/x");
        assert!(same_path(
            "/dav/kai/a%40b.ics",
            "https://a.example/dav/kai/a@b.ics"
        ));
        assert!(same_path("/dav/kai/cal", "/dav/kai/cal/"));
        assert!(!same_path("/dav/kai/cal1/", "/dav/kai/cal2/"));
        assert_eq!(file_name("abc@mail42 x"), "abc-mail42-x");
        assert_eq!(
            with_scheme("cloud.example.org/dav"),
            "https://cloud.example.org/dav"
        );
    }

    /// Läuft nur gegen einen echten Server: `MAIL42_TEST_DAV=http://127.0.0.1:5232/ cargo test -- --ignored dav`.
    /// Benutzer `kai`, Passwort `geheim`.
    #[test]
    #[ignore]
    fn round_trip_against_a_real_server() {
        let url = std::env::var("MAIL42_TEST_DAV").expect("MAIL42_TEST_DAV fehlt");
        let dir = tempfile::tempdir().unwrap();
        let store = Mutex::new(Store::open(&dir.path().join("a.db")).unwrap());
        let id = add(&store, &url, "kai", "geheim").unwrap();
        let (cal, book) = {
            let s = lock(&store);
            let list = connections(&s).unwrap();
            assert!(
                list[0].calendars >= 1 && list[0].address_books >= 1,
                "{:?}",
                list[0]
            );
            assert_eq!(list[0].error, "");
            let cal: i64 = s
                .conn
                .query_row("SELECT id FROM calendars WHERE source_id=?1", [id], |r| {
                    r.get(0)
                })
                .unwrap();
            let book: i64 = s
                .conn
                .query_row(
                    "SELECT id FROM address_books WHERE source_id=?1",
                    [id],
                    |r| r.get(0),
                )
                .unwrap();
            (cal, book)
        };
        // Einen Termin und einen Kontakt anlegen und hinbringen.
        let stamp = chrono::Utc::now().timestamp();
        let event_id = {
            let s = lock(&store);
            let mut draft = calendar::new_draft(&s, 0, chrono::Local::now()).unwrap();
            draft.calendar_id = cal;
            draft.title = format!("Abgleich {stamp}, mit Komma");
            draft.location = "Werkstatt".into();
            draft.repeat = crate::model::RepeatRule::Weekly;
            let event_id = calendar::save(&s, &draft).unwrap();
            let contact = crate::model::Contact {
                id: 0,
                book_id: book,
                name: String::new(),
                first_name: "Änne".into(),
                last_name: format!("Test{stamp}"),
                company: "Müller & Söhne".into(),
                emails: vec![format!("aenne{stamp}@example.org")],
                phones: vec!["+49 6101 1".into()],
                address: "Hauptstraße 1\n61118 Bad Vilbel".into(),
                notes: String::new(),
                initials: String::new(),
                avatar_color: String::new(),
                subtitle: String::new(),
                section: String::new(),
                book_name: String::new(),
            };
            contacts::save(&s, &contact).unwrap();
            event_id
        };
        let moved = sync(&store, id).unwrap();
        assert_eq!(moved.pushed, 2, "{moved:?}");

        // Ein zweites Gerät sieht beides.
        let dir2 = tempfile::tempdir().unwrap();
        let other = Mutex::new(Store::open(&dir2.path().join("b.db")).unwrap());
        let id2 = add(&other, &url, "kai", "geheim").unwrap();
        let (other_event, other_contact) = {
            let s = lock(&other);
            let found: i64 = s
                .conn
                .query_row(
                    "SELECT id FROM events WHERE title=?1",
                    [format!("Abgleich {stamp}, mit Komma")],
                    |r| r.get(0),
                )
                .unwrap();
            let st = calendar::get(&s, found).unwrap();
            assert_eq!(st.ev.location, "Werkstatt");
            assert_eq!(st.ev.rrule, "FREQ=WEEKLY");
            assert_eq!(st.ev.reminder, Some(15), "die Erinnerung kommt mit");
            assert!(!st.raw.is_empty() && !st.etag.is_empty());
            let people = contacts::list(&s, Some(&format!("Test{stamp}"))).unwrap();
            assert_eq!(people.len(), 1);
            assert_eq!(people[0].company, "Müller & Söhne");
            assert_eq!(people[0].address, "Hauptstraße 1\n61118 Bad Vilbel");
            // Dort ändern.
            let mut draft = calendar::draft_of(&st, &Default::default());
            draft.title = format!("Geändert {stamp}");
            draft.reminder_minutes = 120;
            calendar::save(&s, &draft).unwrap();
            let mut person = people[0].clone();
            person.phones.push("+49 171 2".into());
            contacts::save(&s, &person).unwrap();
            (found, people[0].id)
        };
        assert_eq!(sync(&other, id2).unwrap().pushed, 2);

        // Das erste Gerät bekommt die Änderung und löscht dann beides.
        let moved = sync(&store, id).unwrap();
        assert_eq!(moved.pulled, 2, "{moved:?}");
        {
            let s = lock(&store);
            let back = calendar::get(&s, event_id).unwrap();
            assert_eq!(back.ev.title, format!("Geändert {stamp}"));
            assert_eq!(back.ev.reminder, Some(120), "die geänderte Erinnerung auch");
            assert_eq!(back.raw.matches("BEGIN:VALARM").count(), 1);
            let people = contacts::list(&s, Some(&format!("Test{stamp}"))).unwrap();
            assert_eq!(people[0].phones.len(), 2);
        }
        // Nur den Termin der nächsten Woche ändern: Das zweite Gerät sieht genau diesen einen anders.
        let next_week = {
            let s = lock(&store);
            let series = calendar::get(&s, event_id).unwrap();
            let next_week = series.ev.start + 7 * 86_400;
            let mut one =
                calendar::occurrence_draft(&s, event_id, next_week, &Default::default()).unwrap();
            one.title = format!("Einzeln {stamp}");
            one.start += 3_600;
            one.end += 3_600;
            calendar::save(&s, &one).unwrap();
            next_week
        };
        assert_eq!(sync(&store, id).unwrap().pushed, 1);
        sync(&other, id2).unwrap();
        let single = {
            let s = lock(&other);
            let found: i64 = s
                .conn
                .query_row(
                    "SELECT id FROM events WHERE title=?1",
                    [format!("Einzeln {stamp}")],
                    |r| r.get(0),
                )
                .unwrap();
            let st = calendar::get(&s, found).unwrap();
            assert_eq!(st.ev.start, next_week + 3_600);
            assert_eq!(calendar::override_at(&st), Some(next_week));
            // Dort wieder löschen: Die Serie lässt diesen Termin dann aus.
            calendar::delete(&s, found).unwrap();
            found
        };
        assert_eq!(sync(&other, id2).unwrap().pushed, 1);
        sync(&store, id).unwrap();
        {
            let s = lock(&store);
            let _ = single;
            let series = calendar::get(&s, event_id).unwrap();
            assert!(
                series.ev.exdates.contains(&next_week),
                "{:?}",
                series.ev.exdates
            );
            assert!(calendar::overrides_of(&s, &series).unwrap().is_empty());
            let people = contacts::list(&s, Some(&format!("Test{stamp}"))).unwrap();
            calendar::delete(&s, event_id).unwrap();
            contacts::delete(&s, people[0].id).unwrap();
        }
        assert_eq!(sync(&store, id).unwrap().pushed, 2);
        let moved = sync(&other, id2).unwrap();
        assert_eq!(moved.removed, 2, "{moved:?}");
        let s = lock(&other);
        assert!(calendar::get(&s, other_event).is_err());
        assert!(contacts::contact(&s, other_contact).is_err());
        // Ein falsches Passwort wird als solches gemeldet.
        drop(s);
        assert!(matches!(
            add(&other, &url, "kai", "falsch"),
            Err(Mail42Error::Authentication(_))
        ));
    }
}
