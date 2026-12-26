//! Anmeldung beim Postfach-Server (MCP) mit Browser, wie es die MCP-Spezifikation (Stand 2025-11-25,
//! Abschnitt „Authorization“) für entfernte Server vorsieht:
//!
//! 1. Ohne Schlüssel anfragen. Der Server antwortet mit 401 und sagt in `WWW-Authenticate`, wo seine
//!    Beschreibung liegt (`resource_metadata`, RFC 9728), sonst unter `/.well-known/oauth-protected-resource`.
//! 2. Dort steht der Anmeldedienst. Dessen Beschreibung (RFC 8414 oder OpenID) nennt die Adressen für
//!    Anmeldung, Schlüssel und Registrierung.
//! 3. Mail42 meldet sich dort selbst als Programm an (Dynamic Client Registration, RFC 7591).
//! 4. Anmeldung im Browser mit PKCE (S256) und `resource` (RFC 8707), Antwort über eine nur lokal
//!    erreichbare Adresse (RFC 8252), dann Code gegen Schlüssel tauschen.
//! 5. Der kurzlebige Schlüssel wird mit dem dauerhaften erneuert, sobald er abläuft.
//!
//! Der dauerhafte Schlüssel liegt nur im Schlüsselspeicher des Geräts, nie im Repository oder im Klartext.

use std::net::TcpListener;
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use serde_json::{json, Value};

use crate::error::{Mail42Error, Result};
use crate::oauth::{self, Tokens};
use crate::store::Store;

/// Hier liegt die Anmeldung (als JSON) im Schlüsselspeicher.
pub(crate) const SECRET_ID: i64 = -1_000_000_060;

/// Was nach der Anmeldung gespeichert wird.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Saved {
    pub server: String,
    pub resource: String,
    pub token_endpoint: String,
    pub client_id: String,
    pub client_secret: String,
    pub refresh: String,
}

impl Saved {
    pub(crate) fn to_json(&self) -> String {
        json!({
            "server": self.server,
            "resource": self.resource,
            "token_endpoint": self.token_endpoint,
            "client_id": self.client_id,
            "client_secret": self.client_secret,
            "refresh": self.refresh,
        })
        .to_string()
    }

    pub(crate) fn from_json(text: &str) -> Option<Self> {
        let v: Value = serde_json::from_str(text).ok()?;
        let f = |k: &str| v[k].as_str().unwrap_or_default().to_string();
        let saved = Saved {
            server: f("server"),
            resource: f("resource"),
            token_endpoint: f("token_endpoint"),
            client_id: f("client_id"),
            client_secret: f("client_secret"),
            refresh: f("refresh"),
        };
        (!saved.refresh.is_empty() && !saved.token_endpoint.is_empty()).then_some(saved)
    }
}

/// Eine begonnene Anmeldung: Der Browser ist offen, Mail42 wartet auf die Antwort.
pub(crate) struct Pending {
    listener: TcpListener,
    state: String,
    verifier: String,
    redirect: String,
    server: String,
    resource: String,
    token_endpoint: String,
    client_id: String,
    client_secret: String,
    pub cancelled: Arc<AtomicBool>,
}

fn agent() -> Result<ureq::Agent> {
    let tls = native_tls::TlsConnector::new()
        .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
    Ok(ureq::AgentBuilder::new()
        .user_agent(crate::USER_AGENT)
        .tls_connector(Arc::new(tls))
        .timeout_connect(Duration::from_secs(15))
        .timeout(Duration::from_secs(30))
        .build())
}

/// `Bearer resource_metadata="https://…", scope="a b", error="invalid_token"` → Wert eines Parameters.
pub(crate) fn auth_param(header: &str, name: &str) -> Option<String> {
    let b = header.trim().as_bytes();
    let mut i = 0;
    // Das Schema („Bearer“) vorne überspringen, falls es kein Parameter ist.
    let first_space = b.iter().position(|c| *c == b' ').unwrap_or(b.len());
    if !b[..first_space].contains(&b'=') {
        i = first_space;
    }
    while i < b.len() {
        while i < b.len() && (b[i] == b' ' || b[i] == b',') {
            i += 1;
        }
        let key_start = i;
        while i < b.len() && b[i] != b'=' && b[i] != b',' {
            i += 1;
        }
        let key = String::from_utf8_lossy(&b[key_start..i]).trim().to_string();
        if i >= b.len() || b[i] != b'=' {
            continue;
        }
        i += 1;
        while i < b.len() && b[i] == b' ' {
            i += 1;
        }
        let mut value = Vec::new();
        if i < b.len() && b[i] == b'"' {
            i += 1;
            while i < b.len() && b[i] != b'"' {
                if b[i] == b'\\' && i + 1 < b.len() {
                    i += 1;
                }
                value.push(b[i]);
                i += 1;
            }
            i += 1;
        } else {
            while i < b.len() && b[i] != b',' {
                value.push(b[i]);
                i += 1;
            }
        }
        if key.eq_ignore_ascii_case(name) {
            return Some(String::from_utf8_lossy(&value).trim().to_string());
        }
    }
    None
}

/// Nur der Pfad einer Adresse (für Meldungen, ohne Servernamen).
fn path_of(url: &str) -> String {
    let (_, path) = split_origin(url);
    if path.is_empty() {
        "/".into()
    } else {
        path
    }
}

/// Die Adresse des Servers ohne Anhang (#…) und ohne abschließenden Schrägstrich, Schema und Host klein.
pub(crate) fn canonical(url: &str) -> String {
    let url = url
        .trim()
        .split('#')
        .next()
        .unwrap_or("")
        .trim_end_matches('/');
    match url.split_once("://") {
        Some((scheme, rest)) => {
            let (host, path) = rest.split_at(rest.find('/').unwrap_or(rest.len()));
            format!(
                "{}://{}{}",
                scheme.to_lowercase(),
                host.to_lowercase(),
                path
            )
        }
        None => url.to_string(),
    }
}

/// `https://host/pfad` → (`https://host`, `/pfad`), Pfad ohne abschließenden Schrägstrich.
fn split_origin(url: &str) -> (String, String) {
    let url = url.trim().split(['#', '?']).next().unwrap_or("");
    let Some((scheme, rest)) = url.split_once("://") else {
        return (url.to_string(), String::new());
    };
    let (host, path) = rest.split_at(rest.find('/').unwrap_or(rest.len()));
    (
        format!("{scheme}://{host}"),
        path.trim_end_matches('/').to_string(),
    )
}

/// Wo die Beschreibung des MCP-Servers stehen kann, in der Reihenfolge der Spezifikation.
pub(crate) fn resource_metadata_urls(server: &str) -> Vec<String> {
    let (origin, path) = split_origin(server);
    let mut out = vec![];
    if !path.is_empty() {
        out.push(format!(
            "{origin}/.well-known/oauth-protected-resource{path}"
        ));
    }
    out.push(format!("{origin}/.well-known/oauth-protected-resource"));
    out
}

/// Wo die Beschreibung des Anmeldedienstes stehen kann, in der Reihenfolge der Spezifikation.
pub(crate) fn auth_metadata_urls(issuer: &str) -> Vec<String> {
    let (origin, path) = split_origin(issuer);
    if path.is_empty() {
        vec![
            format!("{origin}/.well-known/oauth-authorization-server"),
            format!("{origin}/.well-known/openid-configuration"),
        ]
    } else {
        vec![
            format!("{origin}/.well-known/oauth-authorization-server{path}"),
            format!("{origin}/.well-known/openid-configuration{path}"),
            format!("{origin}{path}/.well-known/openid-configuration"),
        ]
    }
}

/// Kurz, was eine Fehlerantwort sagt: Nummer, Servername und der Anfang des Textes. Damit lässt sich
/// erkennen, ob der Postfach-Server selbst ablehnt oder etwas davor (Firewall, Proxy, Zugangsbeschränkung).
pub(crate) fn describe_status(code: u16, response: ureq::Response) -> String {
    let server = response
        .header("server")
        .unwrap_or_default()
        .trim()
        .to_string();
    let mut text = response.into_string().unwrap_or_default();
    // HTML-Fehlerseiten auf den Text reduzieren.
    if text.contains('<') {
        let mut plain = String::new();
        let mut inside = false;
        for c in text.chars() {
            match c {
                '<' => inside = true,
                '>' => {
                    inside = false;
                    plain.push(' ');
                }
                c if !inside => plain.push(c),
                _ => {}
            }
        }
        text = plain;
    }
    let text: String = text.split_whitespace().collect::<Vec<_>>().join(" ");
    let text: String = text.chars().take(140).collect();
    let mut out = format!("Fehler {code}");
    if !server.is_empty() {
        out.push_str(&format!(", Server „{server}“"));
    }
    if !text.is_empty() {
        out.push_str(&format!(", Antwort „{text}“"));
    }
    out
}

/// JSON von einer Adresse; bei Misserfolg kurz, was passiert ist.
fn fetch_json(agent: &ureq::Agent, url: &str) -> std::result::Result<Value, String> {
    match agent.get(url).set("Accept", "application/json").call() {
        Ok(r) => {
            let text = r.into_string().map_err(|e| e.to_string())?;
            serde_json::from_str(&text).map_err(|_| "keine gültige Beschreibung".to_string())
        }
        Err(ureq::Error::Status(code, r)) => Err(describe_status(code, r)),
        Err(e) => Err(format!("nicht erreichbar ({e})")),
    }
}

fn get_json(agent: &ureq::Agent, url: &str) -> Option<Value> {
    fetch_json(agent, url).ok()
}

/// Was die Anfrage ohne Schlüssel ergibt.
struct Challenge {
    /// 0 = der Server hat ohne Anmeldung geantwortet.
    status: u16,
    metadata_url: Option<String>,
    scope: Option<String>,
    detail: String,
}

fn challenge(agent: &ureq::Agent, server: &str) -> Result<Challenge> {
    let body = json!({
        "jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": {
            "protocolVersion": crate::mcp::PROTOCOL_VERSION,
            "capabilities": {},
            "clientInfo": { "name": "Mail42", "version": env!("CARGO_PKG_VERSION") },
        }
    });
    let result = agent
        .post(server)
        .set("Content-Type", "application/json")
        .set("Accept", "application/json, text/event-stream")
        .set("MCP-Protocol-Version", crate::mcp::PROTOCOL_VERSION)
        .send_string(&body.to_string());
    match result {
        Ok(_) => Ok(Challenge {
            status: 0,
            metadata_url: None,
            scope: None,
            detail: String::new(),
        }),
        Err(ureq::Error::Status(code, r)) => {
            let header = r.header("www-authenticate").unwrap_or_default().to_string();
            Ok(Challenge {
                status: code,
                metadata_url: auth_param(&header, "resource_metadata")
                    .filter(|u| u.starts_with("http")),
                scope: auth_param(&header, "scope").filter(|s| !s.trim().is_empty()),
                detail: describe_status(code, r),
            })
        }
        Err(e) => Err(Mail42Error::Connection(format!(
            "Der Postfach-Server ist nicht erreichbar. Bitte Adresse und Internet prüfen. ({e})"
        ))),
    }
}

/// Bereitet die Anmeldung vor: Server befragen, Mail42 dort anmelden, lokale Empfangsadresse öffnen.
/// Liefert die Adresse für den Browser.
pub(crate) fn begin(server: &str) -> Result<(String, Pending)> {
    crate::mcp::check_url(server)?;
    let server = server.trim().to_string();
    if server.is_empty() {
        return Err(Mail42Error::InvalidInput(
            "Bitte zuerst die Adresse des Postfach-Servers eintragen.".into(),
        ));
    }
    let agent = agent()?;
    let first = challenge(&agent, &server)?;
    if first.status == 0 {
        return Err(Mail42Error::InvalidInput(
            "Dieser Server verlangt keine Anmeldung. Deep Thought kann ihn so benutzen.".into(),
        ));
    }
    let challenged_scope = first.scope.clone();

    // Beschreibung des MCP-Servers (RFC 9728). Auch wenn der Server statt 401 etwas anderes meldet (etwa 403),
    // noch unter den bekannten Adressen nachsehen.
    let mut candidates = vec![];
    candidates.extend(first.metadata_url.clone());
    candidates.extend(resource_metadata_urls(&server));
    let mut tried = vec![];
    let mut resource_meta = None;
    for u in &candidates {
        match fetch_json(&agent, u) {
            Ok(v) if v["authorization_servers"].is_array() => {
                resource_meta = Some(v);
                break;
            }
            Ok(_) => tried.push(format!("{}: keine Anmeldeangaben", path_of(u))),
            Err(e) => tried.push(format!("{}: {e}", path_of(u))),
        }
    }
    let Some(resource_meta) = resource_meta else {
        return Err(Mail42Error::Connection(format!(
            "Schritt 1 (Server fragen): Ohne Anmeldung antwortet der Server mit {}. Angaben zur Anmeldung gibt er nicht heraus ({}). {}",
            first.detail,
            tried.join("; "),
            if first.status == 401 {
                "Er kennt wohl nur feste Schlüssel."
            } else {
                "Vermutlich lässt eine Sperre vor dem Server (Firewall, nur bestimmte Absender erlaubt) Mail42 nicht durch. Das kann nur der Verwalter des Servers freigeben."
            }
        )));
    };
    let issuer = resource_meta["authorization_servers"][0]
        .as_str()
        .unwrap_or_default()
        .to_string();
    let resource = resource_meta["resource"]
        .as_str()
        .map(canonical)
        .unwrap_or_else(|| canonical(&server));
    // Bereiche: die aus der 401-Antwort zählen, sonst alle, die der Server nennt, sonst keine Angabe.
    let scope = challenged_scope.or_else(|| {
        resource_meta["scopes_supported"].as_array().map(|a| {
            a.iter()
                .filter_map(|s| s.as_str())
                .collect::<Vec<_>>()
                .join(" ")
        })
    });

    // Beschreibung des Anmeldedienstes (RFC 8414 / OpenID).
    let auth_meta = auth_metadata_urls(&issuer)
        .iter()
        .find_map(|u| get_json(&agent, u).filter(|v| v["authorization_endpoint"].is_string()))
        .ok_or_else(|| {
            Mail42Error::Connection(
                "Schritt 2 (Anmeldedienst): Der Anmeldedienst des Postfach-Servers antwortet nicht.".into(),
            )
        })?;
    // PKCE ist Pflicht: ohne S256 nicht weitermachen.
    let s256 = auth_meta["code_challenge_methods_supported"]
        .as_array()
        .map(|a| a.iter().any(|m| m.as_str() == Some("S256")))
        .unwrap_or(false);
    if !s256 {
        return Err(Mail42Error::Connection(
            "Schritt 2 (Anmeldedienst): Er unterstützt die sichere Anmeldung (PKCE) nicht. Ein fester Schlüssel geht trotzdem."
                .into(),
        ));
    }
    let authorize = auth_meta["authorization_endpoint"]
        .as_str()
        .unwrap_or_default()
        .to_string();
    let token_endpoint = auth_meta["token_endpoint"]
        .as_str()
        .unwrap_or_default()
        .to_string();
    for endpoint in [&authorize, &token_endpoint] {
        let local =
            endpoint.starts_with("http://127.0.0.1") || endpoint.starts_with("http://localhost");
        if !endpoint.starts_with("https://") && !local {
            return Err(Mail42Error::Connection(
                "Der Anmeldedienst ist nicht verschlüsselt erreichbar (https). Aus Sicherheitsgründen bricht Mail42 ab."
                    .into(),
            ));
        }
    }

    // Lokale Empfangsadresse, nur von diesem Gerät aus erreichbar.
    let listener = TcpListener::bind(("127.0.0.1", 0))
        .map_err(|e| Mail42Error::Connection(format!("Anmeldung kann nicht starten ({e})")))?;
    let port = listener
        .local_addr()
        .map_err(|e| Mail42Error::Connection(e.to_string()))?
        .port();
    let redirect = format!("http://127.0.0.1:{port}/callback");

    // Mail42 beim Anmeldedienst anmelden (RFC 7591).
    let registration = auth_meta["registration_endpoint"].as_str().ok_or_else(|| {
        Mail42Error::Connection(
            "Schritt 3 (Mail42 anmelden): Der Anmeldedienst lässt keine neuen Programme zu. Bitte einen festen Schlüssel verwenden.".into(),
        )
    })?;
    let mut request = json!({
        "client_name": "Mail42",
        "redirect_uris": [redirect],
        "grant_types": ["authorization_code", "refresh_token"],
        "response_types": ["code"],
        "token_endpoint_auth_method": "none",
    });
    if let Some(scope) = &scope {
        request["scope"] = json!(scope);
    }
    let answer = match agent
        .post(registration)
        .set("Content-Type", "application/json")
        .send_string(&request.to_string())
    {
        Ok(r) => r.into_string().unwrap_or_default(),
        Err(ureq::Error::Status(code, r)) => {
            let text = r.into_string().unwrap_or_default();
            return Err(Mail42Error::Connection(format!(
                "Schritt 3 (Mail42 anmelden): Der Anmeldedienst nimmt Mail42 nicht an (Fehler {code}). {}",
                text.chars().take(200).collect::<String>()
            )));
        }
        Err(e) => return Err(Mail42Error::Connection(e.to_string())),
    };
    let client: Value = serde_json::from_str(&answer).unwrap_or(Value::Null);
    let client_id = client["client_id"].as_str().unwrap_or_default().to_string();
    if client_id.is_empty() {
        return Err(Mail42Error::Connection(
            "Der Anmeldedienst hat Mail42 keine Kennung gegeben.".into(),
        ));
    }
    let client_secret = client["client_secret"]
        .as_str()
        .unwrap_or_default()
        .to_string();

    let state = oauth::random_token(24)?;
    let verifier = oauth::random_token(48)?;
    let separator = if authorize.contains('?') { '&' } else { '?' };
    let mut url = format!(
        "{authorize}{separator}response_type=code&client_id={}&redirect_uri={}&state={}&code_challenge={}&code_challenge_method=S256&resource={}",
        oauth::url_encode(&client_id),
        oauth::url_encode(&redirect),
        oauth::url_encode(&state),
        oauth::challenge(&verifier),
        oauth::url_encode(&resource),
    );
    if let Some(scope) = &scope {
        url.push_str(&format!("&scope={}", oauth::url_encode(scope)));
    }
    Ok((
        url,
        Pending {
            listener,
            state,
            verifier,
            redirect,
            server,
            resource,
            token_endpoint,
            client_id,
            client_secret,
            cancelled: Arc::new(AtomicBool::new(false)),
        },
    ))
}

/// Wartet auf die Anmeldung im Browser und liefert, was gespeichert wird, samt kurzlebigem Schlüssel.
pub(crate) fn finish(pending: Pending, timeout: Duration) -> Result<(Saved, Tokens)> {
    let p = &pending;
    let tokens = oauth::wait_for_code(&p.listener, &p.state, &p.cancelled, timeout, |code| {
        oauth::token_request(
            &p.token_endpoint,
            &[
                ("grant_type", "authorization_code"),
                ("code", code),
                ("redirect_uri", &p.redirect),
                ("client_id", &p.client_id),
                ("code_verifier", &p.verifier),
                ("resource", &p.resource),
            ],
            &p.client_secret,
        )
    })?;
    let saved = Saved {
        server: p.server.clone(),
        resource: p.resource.clone(),
        token_endpoint: p.token_endpoint.clone(),
        client_id: p.client_id.clone(),
        client_secret: p.client_secret.clone(),
        refresh: tokens.refresh.clone().unwrap_or_default(),
    };
    Ok((saved, tokens))
}

// ---------- Kurzlebiger Schlüssel ----------

struct Cached {
    server: String,
    access: String,
    until: Instant,
}

fn cache() -> &'static Mutex<Option<Cached>> {
    static CACHE: OnceLock<Mutex<Option<Cached>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(None))
}

pub(crate) fn remember(server: &str, tokens: &Tokens) {
    // Eine Minute Puffer, damit der Schlüssel nicht mitten in einer Anfrage abläuft.
    let life = tokens.expires_in.saturating_sub(60).max(30);
    *cache().lock().unwrap() = Some(Cached {
        server: server.to_string(),
        access: tokens.access.clone(),
        until: Instant::now() + Duration::from_secs(life),
    });
}

pub(crate) fn forget() {
    *cache().lock().unwrap() = None;
}

pub(crate) fn load(store: &Store) -> Option<Saved> {
    crate::secrets::password(store, SECRET_ID)
        .ok()
        .and_then(|t| Saved::from_json(&t))
}

/// Ein gültiger kurzlebiger Schlüssel für `server`, notfalls frisch geholt. `None`: nicht angemeldet.
pub(crate) fn access_token(store: &Mutex<Store>, server: &str) -> Result<Option<String>> {
    let saved = {
        let s = store.lock().unwrap_or_else(|p| p.into_inner());
        load(&s)
    };
    let Some(saved) = saved.filter(|s| canonical(&s.server) == canonical(server)) else {
        return Ok(None);
    };
    if let Some(c) = cache().lock().unwrap().as_ref() {
        if c.server == saved.server && Instant::now() < c.until {
            return Ok(Some(c.access.clone()));
        }
    }
    let tokens = oauth::token_request(
        &saved.token_endpoint,
        &[
            ("grant_type", "refresh_token"),
            ("refresh_token", &saved.refresh),
            ("client_id", &saved.client_id),
            ("resource", &saved.resource),
        ],
        &saved.client_secret,
    )
    .map_err(|e| match e {
        Mail42Error::Authentication(_) => Mail42Error::Authentication(
            "Die Anmeldung beim Postfach-Server ist abgelaufen. Bitte in den Einstellungen neu anmelden.".into(),
        ),
        other => other,
    })?;
    // Der Dienst gibt meist einen neuen dauerhaften Schlüssel mit (Pflicht bei Programmen ohne Geheimnis).
    if let Some(new_refresh) = tokens.refresh.as_ref().filter(|r| **r != saved.refresh) {
        let updated = Saved {
            refresh: new_refresh.clone(),
            ..saved.clone()
        };
        let s = store.lock().unwrap_or_else(|p| p.into_inner());
        crate::secrets::set_password(&s, SECRET_ID, &updated.to_json())?;
    }
    remember(&saved.server, &tokens);
    Ok(Some(tokens.access))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_www_authenticate_header() {
        let h = r#"Bearer error="invalid_token", resource_metadata="https://mcp.firma.example/.well-known/oauth-protected-resource", scope="mail:read mail:write""#;
        assert_eq!(
            auth_param(h, "resource_metadata").as_deref(),
            Some("https://mcp.firma.example/.well-known/oauth-protected-resource")
        );
        assert_eq!(
            auth_param(h, "scope").as_deref(),
            Some("mail:read mail:write")
        );
        assert_eq!(auth_param(h, "error").as_deref(), Some("invalid_token"));
        assert_eq!(
            auth_param("Bearer realm=mcp", "realm").as_deref(),
            Some("mcp")
        );
        assert_eq!(auth_param("Bearer", "scope"), None);
    }

    #[test]
    fn well_known_addresses_follow_the_spec() {
        assert_eq!(
            resource_metadata_urls("https://firma.example/public/mcp"),
            vec![
                "https://firma.example/.well-known/oauth-protected-resource/public/mcp",
                "https://firma.example/.well-known/oauth-protected-resource",
            ]
        );
        assert_eq!(
            auth_metadata_urls("https://auth.example/tenant1"),
            vec![
                "https://auth.example/.well-known/oauth-authorization-server/tenant1",
                "https://auth.example/.well-known/openid-configuration/tenant1",
                "https://auth.example/tenant1/.well-known/openid-configuration",
            ]
        );
        assert_eq!(auth_metadata_urls("https://auth.example/").len(), 2);
        assert_eq!(
            canonical("HTTPS://MCP.Firma.example/mcp/#x"),
            "https://mcp.firma.example/mcp"
        );
    }

    #[test]
    fn saved_sign_in_round_trips() {
        let s = Saved {
            server: "https://mcp.firma.example/mcp".into(),
            resource: "https://mcp.firma.example/mcp".into(),
            token_endpoint: "https://mcp.firma.example/token".into(),
            client_id: "abc".into(),
            client_secret: String::new(),
            refresh: "r1".into(),
        };
        assert_eq!(Saved::from_json(&s.to_json()), Some(s));
        assert_eq!(Saved::from_json("{}"), None);
    }
}
