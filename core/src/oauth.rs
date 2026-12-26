//! Moderne Anmeldung (OAuth2) für Microsoft 365 und Google.
//!
//! Der Nutzer meldet sich im Browser beim Anbieter an, mit zweitem Faktor, wenn der Anbieter das verlangt.
//! Mail42 sieht das Passwort nie. Es bekommt nur einen Schlüssel, der ausschließlich für Mail gilt
//! und den der Nutzer beim Anbieter jederzeit widerrufen kann. Dieser Schlüssel liegt im Schlüsselbund.
//!
//! Ablauf nach RFC 8252 (Anmeldung für installierte Programme) mit PKCE (RFC 7636):
//! Browser öffnen, Antwort auf einer nur lokal erreichbaren Adresse empfangen, Code gegen Schlüssel tauschen.

use std::collections::HashMap;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use base64::Engine as _;
use sha2::{Digest, Sha256};

use crate::error::{Mail42Error, Result};
use crate::model::{OAuthProvider, Security};
use crate::store::Store;

/// Wohin sich Mail42 beim Anbieter wendet und welche Server zum Konto gehören.
#[derive(Debug, Clone)]
pub(crate) struct Endpoints {
    pub authorize: String,
    pub token: String,
    pub scope: &'static str,
    /// Adresse, unter der der Browser die Antwort abliefert (ohne Port).
    pub redirect_host: &'static str,
    pub imap: (&'static str, u16, Security),
    pub smtp: (&'static str, u16, Security),
}

pub(crate) fn endpoints(provider: OAuthProvider) -> Endpoints {
    match provider {
        OAuthProvider::Microsoft => Endpoints {
            authorize: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize".into(),
            token: "https://login.microsoftonline.com/common/oauth2/v2.0/token".into(),
            scope: "https://outlook.office.com/IMAP.AccessAsUser.All https://outlook.office.com/SMTP.Send offline_access",
            redirect_host: "http://localhost",
            imap: ("outlook.office365.com", 993, Security::Tls),
            smtp: ("smtp.office365.com", 587, Security::StartTls),
        },
        OAuthProvider::Google => Endpoints {
            authorize: "https://accounts.google.com/o/oauth2/v2/auth".into(),
            token: "https://oauth2.googleapis.com/token".into(),
            scope: "https://mail.google.com/ https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/carddav",
            redirect_host: "http://127.0.0.1",
            imap: ("imap.gmail.com", 993, Security::Tls),
            smtp: ("smtp.gmail.com", 465, Security::Tls),
        },
    }
}

/// Nur Kalender und Kontakte von Google, ohne Zugriff auf die Mails (Kai 13.12.2026: Google-Kalender auch ohne
/// Google-Mailkonto).
pub(crate) const GOOGLE_CALENDAR_SCOPE: &str =
    "https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/carddav";

pub(crate) fn provider_key(provider: OAuthProvider) -> &'static str {
    match provider {
        OAuthProvider::Microsoft => "microsoft",
        OAuthProvider::Google => "google",
    }
}

pub(crate) fn provider_from_key(key: &str) -> Option<OAuthProvider> {
    match key {
        "microsoft" => Some(OAuthProvider::Microsoft),
        "google" => Some(OAuthProvider::Google),
        _ => None,
    }
}

pub(crate) fn provider_name(provider: OAuthProvider) -> &'static str {
    match provider {
        OAuthProvider::Microsoft => "Microsoft",
        OAuthProvider::Google => "Google",
    }
}

/// Die Kennung, unter der Mail42 beim Anbieter eingetragen ist. Die Firma legt sie einmal an.
#[derive(Debug, Clone, Default, PartialEq)]
pub(crate) struct ClientApp {
    pub id: String,
    /// Google gibt Programmen zusätzlich ein „Clientgeheimnis“ mit. Microsoft braucht keins.
    pub secret: String,
}

/// Die Kennung, die beim Bauen mitgegeben wurde (GitHub-Geheimnisse MAIL42_GOOGLE_CLIENT_ID,
/// MAIL42_GOOGLE_CLIENT_SECRET, MAIL42_MICROSOFT_CLIENT_ID). Damit klappt „Mit Google anmelden“
/// sofort, wie bei anderen Mail-Programmen, ohne dass jemand etwas einträgt. Bei Programmen auf
/// Rechner und Telefon gilt das Clientgeheimnis laut Google nicht als geheim; die Sicherheit kommt
/// von PKCE. Im öffentlichen Quelltext steht trotzdem nichts davon.
pub(crate) fn built_in_app(provider: OAuthProvider) -> ClientApp {
    let (id, secret) = match provider {
        OAuthProvider::Google => (
            option_env!("MAIL42_GOOGLE_CLIENT_ID"),
            option_env!("MAIL42_GOOGLE_CLIENT_SECRET"),
        ),
        OAuthProvider::Microsoft => (option_env!("MAIL42_MICROSOFT_CLIENT_ID"), None),
    };
    ClientApp {
        id: id.unwrap_or_default().trim().to_string(),
        secret: secret.unwrap_or_default().trim().to_string(),
    }
}

/// Eine von Hand eingetragene Kennung (Einstellungen › Pro) geht vor, sonst gilt die eingebaute.
pub(crate) fn client_app(store: &Store, provider: OAuthProvider) -> ClientApp {
    let own = stored_app(store, provider);
    if own.id.is_empty() {
        built_in_app(provider)
    } else {
        own
    }
}

pub(crate) fn stored_app(store: &Store, provider: OAuthProvider) -> ClientApp {
    let key = provider_key(provider);
    ClientApp {
        id: store
            .setting(&format!("oauth_client:{key}"))
            .unwrap_or_default(),
        secret: store
            .setting(&format!("oauth_secret:{key}"))
            .unwrap_or_default(),
    }
}

pub(crate) fn set_client_app(
    store: &Store,
    provider: OAuthProvider,
    app: &ClientApp,
) -> Result<()> {
    let key = provider_key(provider);
    for (name, value) in [("oauth_client", &app.id), ("oauth_secret", &app.secret)] {
        let name = format!("{name}:{key}");
        if value.trim().is_empty() {
            store.delete_setting(&name)?;
        } else {
            store.set_setting(&name, value.trim())?;
        }
    }
    Ok(())
}

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Tokens {
    pub access: String,
    /// Kommt beim ersten Mal immer, beim Erneuern nur, wenn der Anbieter ihn austauscht.
    pub refresh: Option<String>,
    pub expires_in: u64,
}

pub(crate) fn random_token(bytes: usize) -> Result<String> {
    let mut buf = vec![0u8; bytes];
    getrandom::getrandom(&mut buf)
        .map_err(|e| Mail42Error::Credentials(format!("Kein Zufall verfügbar ({e})")))?;
    Ok(base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(buf))
}

pub(crate) fn challenge(verifier: &str) -> String {
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()))
}

pub(crate) fn url_encode(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for b in text.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => {
                out.push(b as char)
            }
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

pub(crate) fn url_decode(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'%' if i + 2 < bytes.len() => {
                let hex = |b: u8| (b as char).to_digit(16).map(|d| d as u8);
                match (hex(bytes[i + 1]), hex(bytes[i + 2])) {
                    (Some(hi), Some(lo)) => {
                        out.push(hi * 16 + lo);
                        i += 3;
                        continue;
                    }
                    _ => out.push(b'%'),
                }
            }
            b'+' => out.push(b' '),
            b => out.push(b),
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Eine begonnene Anmeldung: Der Browser ist offen, Mail42 wartet auf die Antwort.
pub(crate) struct Pending {
    listener: TcpListener,
    state: String,
    verifier: String,
    redirect: String,
    endpoints: Endpoints,
    app: ClientApp,
    pub provider: OAuthProvider,
    pub cancelled: Arc<AtomicBool>,
}

/// Bereitet die Anmeldung vor und liefert die Adresse, die im Browser geöffnet werden soll.
pub(crate) fn begin(
    provider: OAuthProvider,
    endpoints: Endpoints,
    app: ClientApp,
    email: &str,
) -> Result<(String, Pending)> {
    if app.id.trim().is_empty() {
        return Err(Mail42Error::InvalidInput(format!(
            "Die Anmeldung über {} ist noch nicht eingerichtet. Das geht einmalig in den Einstellungen unter „Anmeldung über Microsoft und Google“.",
            provider_name(provider)
        )));
    }
    // Nur von diesem Rechner aus erreichbar, der Port ist jedes Mal ein anderer freier.
    let listener = TcpListener::bind(("127.0.0.1", 0))
        .map_err(|e| Mail42Error::Connection(format!("Anmeldung kann nicht starten ({e})")))?;
    let port = listener
        .local_addr()
        .map_err(|e| Mail42Error::Connection(e.to_string()))?
        .port();
    let redirect = format!("{}:{port}", endpoints.redirect_host);
    let state = random_token(24)?;
    let verifier = random_token(48)?;
    let mut url = format!(
        "{}?response_type=code&client_id={}&redirect_uri={}&scope={}&state={}&code_challenge={}&code_challenge_method=S256",
        endpoints.authorize,
        url_encode(app.id.trim()),
        url_encode(&redirect),
        url_encode(endpoints.scope),
        url_encode(&state),
        challenge(&verifier),
    );
    if !email.trim().is_empty() {
        url.push_str(&format!("&login_hint={}", url_encode(email.trim())));
    }
    match provider {
        // Google gibt den dauerhaften Schlüssel nur mit diesen beiden Angaben heraus.
        OAuthProvider::Google => url.push_str("&access_type=offline&prompt=consent"),
        OAuthProvider::Microsoft => url.push_str("&prompt=select_account"),
    }
    Ok((
        url,
        Pending {
            listener,
            state,
            verifier,
            redirect,
            endpoints,
            app,
            provider,
            cancelled: Arc::new(AtomicBool::new(false)),
        },
    ))
}

/// Was der Browser nach der Anmeldung abliefert: Zeile „GET /?code=…&state=… HTTP/1.1“.
fn parse_redirect(request_line: &str) -> HashMap<String, String> {
    let target = request_line.split_whitespace().nth(1).unwrap_or("");
    let query = target.split_once('?').map(|(_, q)| q).unwrap_or("");
    query
        .split('&')
        .filter_map(|pair| pair.split_once('='))
        .map(|(k, v)| (url_decode(k), url_decode(v)))
        .collect()
}

fn answer_page(ok: bool, text: &str) -> String {
    let title = if ok {
        "Anmeldung abgeschlossen"
    } else {
        "Anmeldung nicht abgeschlossen"
    };
    let body = format!(
        "<!doctype html><html lang=\"de\"><head><meta charset=\"utf-8\"><title>Mail42</title>\
<style>body{{font-family:'Segoe UI',system-ui,sans-serif;background:#f6f6f7;color:#1c1c1e;display:flex;align-items:center;justify-content:center;height:100vh;margin:0}}\
div{{background:#fff;border-radius:16px;padding:40px 48px;max-width:420px;box-shadow:0 8px 30px rgba(0,0,0,.08)}}h1{{font-size:22px;margin:0 0 10px}}p{{margin:0;line-height:1.5;color:#555}}</style>\
</head><body><div><h1>{title}</h1><p>{}</p></div></body></html>",
        html_escape::encode_text(text)
    );
    format!(
        "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{body}",
        body.len()
    )
}

/// Seite für Android: Knopf zurück in die App (Schema mail42://, im Manifest eingetragen),
/// dazu ein Versuch, gleich selbst zurückzuspringen.
#[cfg(target_os = "android")]
fn return_page() -> String {
    let body = "<!doctype html><html lang=\"de\"><head><meta charset=\"utf-8\">\
<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><title>Mail42</title>\
<style>body{font-family:system-ui,sans-serif;background:#f6f6f7;color:#1c1c1e;display:flex;align-items:center;justify-content:center;height:100vh;margin:0}\
div{background:#fff;border-radius:16px;padding:32px 28px;max-width:420px;margin:16px;box-shadow:0 8px 30px rgba(0,0,0,.08);text-align:center}\
h1{font-size:22px;margin:0 0 10px}p{margin:0 0 22px;line-height:1.5;color:#555}\
a{display:inline-block;background:#E86F00;color:#fff;text-decoration:none;font-weight:600;padding:12px 26px;border-radius:999px}</style>\
</head><body><div><h1>Fast geschafft</h1><p>Zurück zu Mail42, dort wird die Anmeldung abgeschlossen.</p>\
<a href=\"mail42://anmeldung\">Zurück zu Mail42</a></div>\
<script>setTimeout(function(){location.href='mail42://anmeldung'},400)</script></body></html>";
    format!(
        "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{body}",
        body.len()
    )
}

/// Wartet auf die Antwort aus dem Browser und tauscht sie gegen die Schlüssel.
pub(crate) fn finish(pending: Pending, timeout: Duration) -> Result<Tokens> {
    let p = &pending;
    let tokens = wait_for_code(&p.listener, &p.state, &p.cancelled, timeout, |code| {
        token_request(
            &p.endpoints.token,
            &[
                ("grant_type", "authorization_code"),
                ("code", code),
                ("redirect_uri", &p.redirect),
                ("client_id", p.app.id.trim()),
                ("code_verifier", &p.verifier),
            ],
            &p.app.secret,
        )
    })?;
    if tokens.refresh.is_none() {
        return Err(Mail42Error::Authentication(
            "Der Anbieter hat keinen dauerhaften Schlüssel mitgegeben. Bitte die Einrichtung der Anmeldung prüfen.".into(),
        ));
    }
    Ok(tokens)
}

/// Wartet auf die Weiterleitung aus dem Browser (nur die mit dem passenden `state` zählt), tauscht den
/// Code mit `exchange` und zeigt im Browser eine kurze Seite, ob es geklappt hat.
pub(crate) fn wait_for_code(
    listener: &TcpListener,
    state: &str,
    cancelled: &AtomicBool,
    timeout: Duration,
    exchange: impl FnOnce(&str) -> Result<Tokens>,
) -> Result<Tokens> {
    let mut exchange = Some(exchange);
    let deadline = Instant::now() + timeout;
    listener
        .set_nonblocking(true)
        .map_err(|e| Mail42Error::Connection(e.to_string()))?;
    loop {
        if cancelled.load(Ordering::Relaxed) {
            return Err(Mail42Error::Authentication(
                "Die Anmeldung wurde abgebrochen.".into(),
            ));
        }
        if Instant::now() >= deadline {
            return Err(Mail42Error::Authentication(
                "Die Anmeldung im Browser wurde nicht abgeschlossen.".into(),
            ));
        }
        let mut stream = match listener.accept() {
            Ok((stream, _)) => stream,
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                std::thread::sleep(Duration::from_millis(150));
                continue;
            }
            Err(e) => return Err(Mail42Error::Connection(e.to_string())),
        };
        let _ = stream.set_nonblocking(false);
        let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
        let mut buf = [0u8; 8192];
        let mut request = Vec::new();
        while !request.windows(2).any(|w| w == b"\r\n") && request.len() < 16 * 1024 {
            match stream.read(&mut buf) {
                Ok(0) | Err(_) => break,
                Ok(n) => request.extend_from_slice(&buf[..n]),
            }
        }
        let text = String::from_utf8_lossy(&request);
        let params = parse_redirect(text.lines().next().unwrap_or(""));
        // Browser fragen nebenbei nach einem Symbol für die Seite. Das ist nicht die Antwort.
        if !params.contains_key("code") && !params.contains_key("error") {
            let _ = stream.write_all(
                b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
            );
            continue;
        }
        // Nur die Antwort auf genau diese Anmeldung zählt.
        if params.get("state") != Some(&state.to_string()) {
            let _ = stream.write_all(
                answer_page(false, "Diese Antwort gehört nicht zur laufenden Anmeldung.")
                    .as_bytes(),
            );
            continue;
        }
        if let Some(error) = params.get("error") {
            let detail = params
                .get("error_description")
                .cloned()
                .unwrap_or_else(|| error.clone());
            let _ = stream.write_all(
                answer_page(
                    false,
                    "Du kannst dieses Fenster schließen und es in Mail42 noch einmal versuchen.",
                )
                .as_bytes(),
            );
            return Err(Mail42Error::Authentication(if error == "access_denied" {
                "Die Anmeldung wurde im Browser abgelehnt.".into()
            } else {
                format!("Der Anbieter meldet: {detail}")
            }));
        }
        let code = params.get("code").cloned().unwrap_or_default();
        // Android: Die App liegt jetzt im Hintergrund und darf dort oft nicht ins Netz
        // (Namensauflösung scheitert). Darum sofort antworten und zurück in die App
        // schicken; den Code tauscht sie dann im Vordergrund (token_request versucht neu).
        #[cfg(target_os = "android")]
        {
            let _ = stream.write_all(return_page().as_bytes());
            let _ = stream.flush();
            return (exchange.take().expect("nur einmal"))(&code);
        }
        #[allow(unreachable_code)]
        let result = (exchange.take().expect("nur einmal"))(&code);
        let page = match &result {
            Ok(_) => answer_page(
                true,
                "Du kannst dieses Fenster schließen und zu Mail42 zurückkehren.",
            ),
            Err(_) => answer_page(
                false,
                "Mail42 zeigt dir, was nicht geklappt hat. Dieses Fenster kannst du schließen.",
            ),
        };
        let _ = stream.write_all(page.as_bytes());
        let _ = stream.flush();
        return result;
    }
}

/// Holt mit dem dauerhaften Schlüssel einen neuen kurzlebigen.
pub(crate) fn refresh(
    endpoints: &Endpoints,
    app: &ClientApp,
    refresh_token: &str,
) -> Result<Tokens> {
    token_request(
        &endpoints.token,
        &[
            ("grant_type", "refresh_token"),
            ("refresh_token", refresh_token),
            ("client_id", app.id.trim()),
        ],
        &app.secret,
    )
}

fn agent() -> Result<ureq::Agent> {
    let tls = native_tls::TlsConnector::new()
        .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
    Ok(ureq::AgentBuilder::new()
        .user_agent(crate::USER_AGENT)
        .tls_connector(Arc::new(tls))
        .timeout(Duration::from_secs(30))
        .build())
}

pub(crate) fn token_request(url: &str, form: &[(&str, &str)], secret: &str) -> Result<Tokens> {
    let mut body: Vec<(&str, &str)> = form.to_vec();
    if !secret.trim().is_empty() {
        body.push(("client_secret", secret.trim()));
    }
    // Android schickt nach der Anmeldung im Browser die App in den Hintergrund; dort
    // scheitert die Namensauflösung oft kurz („No address associated with hostname“).
    // Erreicht hat die Anfrage dann niemanden, also bis gut eine Minute lang neu versuchen,
    // spätestens wenn man zurück in die App wechselt, klappt es.
    let agent = agent()?;
    let mut waited = 0u64;
    let response = loop {
        let r = agent.post(url).send_form(&body);
        match &r {
            Err(ureq::Error::Transport(t))
                if matches!(t.kind(), ureq::ErrorKind::Dns | ureq::ErrorKind::ConnectionFailed)
                    && waited < 70 =>
            {
                let pause = (1 + waited / 4).min(5);
                std::thread::sleep(Duration::from_secs(pause));
                waited += pause;
            }
            _ => break r,
        }
    };
    let (ok, text) = match response {
        Ok(r) => (true, r.into_string().unwrap_or_default()),
        Err(ureq::Error::Status(_, r)) => (false, r.into_string().unwrap_or_default()),
        Err(e) => {
            return Err(Mail42Error::Connection(format!(
                "Der Anmeldedienst ist nicht erreichbar ({e})"
            )))
        }
    };
    let json: serde_json::Value = serde_json::from_str(&text).unwrap_or(serde_json::Value::Null);
    let field = |name: &str| json.get(name).and_then(|v| v.as_str()).map(str::to_string);
    if !ok || field("access_token").is_none() {
        let code = field("error").unwrap_or_default();
        let detail = field("error_description").unwrap_or_else(|| code.clone());
        // Erste Zeile reicht, Microsoft hängt Kennungen und Zeitstempel an.
        let detail = detail.lines().next().unwrap_or("").trim().to_string();
        return Err(Mail42Error::Authentication(if code == "invalid_grant" {
            format!("Die Anmeldung ist abgelaufen oder wurde widerrufen. Bitte neu anmelden. ({detail})")
        } else if detail.is_empty() {
            "Der Anmeldedienst hat unerwartet geantwortet.".into()
        } else {
            format!("Der Anbieter meldet: {detail}")
        }));
    }
    Ok(Tokens {
        access: field("access_token").unwrap_or_default(),
        refresh: field("refresh_token").filter(|r| !r.is_empty()),
        expires_in: json
            .get("expires_in")
            .and_then(|v| {
                v.as_u64()
                    .or_else(|| v.as_str().and_then(|s| s.parse().ok()))
            })
            .unwrap_or(3600),
    })
}

// ---------- Was im Schlüsselbund liegt ----------

const SECRET_MARK: &str = "mail42-oauth";

/// So liegt eine moderne Anmeldung im Schlüsselbund: Kennzeichen, Anbieter, dauerhafter Schlüssel.
pub(crate) fn pack_secret(provider: OAuthProvider, refresh_token: &str) -> String {
    format!("{SECRET_MARK}\n{}\n{refresh_token}", provider_key(provider))
}

pub(crate) fn unpack_secret(secret: &str) -> Option<(OAuthProvider, String)> {
    let mut lines = secret.splitn(3, '\n');
    if lines.next()? != SECRET_MARK {
        return None;
    }
    let provider = provider_from_key(lines.next()?)?;
    Some((provider, lines.next()?.to_string()))
}

/// Womit sich Mail42 am Mailserver ausweist.
#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Credential {
    Password(String),
    /// Kurzlebiger Schlüssel aus der modernen Anmeldung.
    Bearer(String),
}

/// Kurzlebige Schlüssel gelten etwa eine Stunde und bleiben nur im Arbeitsspeicher.
/// (Datenordner, Konto) → (Schlüssel, gültig bis)
type TokenCache = Mutex<HashMap<(String, i64), (String, Instant)>>;

fn cache() -> &'static TokenCache {
    static CACHE: OnceLock<TokenCache> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

pub(crate) fn remember(scope: &str, account_id: i64, tokens: &Tokens) {
    // Zwei Minuten Luft, damit ein Schlüssel nicht mitten im Abgleich abläuft.
    let valid = Duration::from_secs(tokens.expires_in.saturating_sub(120));
    cache().lock().unwrap().insert(
        (scope.to_string(), account_id),
        (tokens.access.clone(), Instant::now() + valid),
    );
}

pub(crate) fn forget(scope: &str, account_id: i64) {
    cache()
        .lock()
        .unwrap()
        .remove(&(scope.to_string(), account_id));
}

/// Liefert das Passwort oder einen gültigen kurzlebigen Schlüssel für das Konto.
/// `scope` unterscheidet mehrere Datenordner im selben Programm (Tests).
pub(crate) fn credential(
    store: &Mutex<Store>,
    scope: &str,
    account_id: i64,
    endpoints_for: &dyn Fn(OAuthProvider) -> Endpoints,
) -> Result<Credential> {
    let (provider, refresh_token, app) = {
        let s = store.lock().unwrap();
        let secret = crate::secrets::password(&s, account_id)?;
        match unpack_secret(&secret) {
            None => return Ok(Credential::Password(secret)),
            Some((provider, token)) => (provider, token, client_app(&s, provider)),
        }
    };
    if let Some((token, until)) = cache()
        .lock()
        .unwrap()
        .get(&(scope.to_string(), account_id))
    {
        if Instant::now() < *until {
            return Ok(Credential::Bearer(token.clone()));
        }
    }
    // Ohne Sperre ins Internet, damit die App währenddessen bedienbar bleibt.
    let tokens = refresh(&endpoints_for(provider), &app, &refresh_token)?;
    if let Some(new) = tokens.refresh.as_deref().filter(|n| *n != refresh_token) {
        let s = store.lock().unwrap();
        crate::secrets::set_password(&s, account_id, &pack_secret(provider, new))?;
    }
    remember(scope, account_id, &tokens);
    Ok(Credential::Bearer(tokens.access))
}

/// Die Antwort, mit der sich ein Programm per XOAUTH2 am Mailserver ausweist.
pub(crate) fn xoauth2(user: &str, token: &str) -> String {
    format!("user={user}\x01auth=Bearer {token}\x01\x01")
}

pub(crate) struct XOAuth2 {
    pub user: String,
    pub token: String,
}

impl imap::Authenticator for XOAuth2 {
    type Response = String;
    fn process(&self, _challenge: &[u8]) -> String {
        xoauth2(&self.user, &self.token)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader};
    use std::net::TcpStream;
    use std::sync::atomic::AtomicUsize;

    /// Ein nachgebauter Anmeldedienst: beantwortet jede Anfrage mit der nächsten vorbereiteten Antwort
    /// und merkt sich, was gefragt wurde.
    fn fake_token_server(
        answers: Vec<(u16, &'static str)>,
    ) -> (String, Arc<Mutex<Vec<String>>>, Arc<AtomicUsize>) {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let url = format!(
            "http://127.0.0.1:{}/token",
            listener.local_addr().unwrap().port()
        );
        let seen = Arc::new(Mutex::new(vec![]));
        let count = Arc::new(AtomicUsize::new(0));
        let (seen2, count2) = (seen.clone(), count.clone());
        std::thread::spawn(move || {
            for (status, body) in answers {
                let Ok((stream, _)) = listener.accept() else {
                    return;
                };
                let mut reader = BufReader::new(stream);
                let mut length = 0usize;
                loop {
                    let mut line = String::new();
                    if reader.read_line(&mut line).unwrap_or(0) == 0 || line == "\r\n" {
                        break;
                    }
                    if let Some(v) = line.to_lowercase().strip_prefix("content-length:") {
                        length = v.trim().parse().unwrap_or(0);
                    }
                }
                let mut form = vec![0u8; length];
                reader.read_exact(&mut form).unwrap();
                seen2
                    .lock()
                    .unwrap()
                    .push(String::from_utf8_lossy(&form).into_owned());
                count2.fetch_add(1, Ordering::SeqCst);
                let mut stream = reader.into_inner();
                let _ = stream.write_all(
                    format!(
                        "HTTP/1.1 {status} X\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                        body.len()
                    )
                    .as_bytes(),
                );
            }
        });
        (url, seen, count)
    }

    fn test_endpoints(token: &str) -> Endpoints {
        Endpoints {
            authorize: "https://anmeldung.example/authorize".into(),
            token: token.to_string(),
            ..endpoints(OAuthProvider::Microsoft)
        }
    }

    #[test]
    fn eingetragene_kennung_geht_vor_sonst_die_eingebaute() {
        let dir = tempfile::tempdir().unwrap();
        let s = Store::open(&dir.path().join("t.db")).unwrap();
        for provider in [OAuthProvider::Google, OAuthProvider::Microsoft] {
            // Nichts eingetragen: die beim Bauen mitgegebene Kennung (im Test meist leer).
            assert_eq!(client_app(&s, provider), built_in_app(provider));
            set_client_app(&s, provider, &app()).unwrap();
            assert_eq!(client_app(&s, provider), app());
            // Wieder geleert: zurück zur eingebauten.
            set_client_app(&s, provider, &ClientApp::default()).unwrap();
            assert_eq!(client_app(&s, provider), built_in_app(provider));
        }
    }

    fn app() -> ClientApp {
        ClientApp {
            id: "mail42-kennung".into(),
            secret: String::new(),
        }
    }

    fn param(url: &str, name: &str) -> String {
        let query = url.split_once('?').unwrap().1;
        query
            .split('&')
            .filter_map(|p| p.split_once('='))
            .find(|(k, _)| *k == name)
            .map(|(_, v)| url_decode(v))
            .unwrap_or_default()
    }

    /// Spielt den Browser: liefert die Antwort des Anbieters an der lokalen Adresse ab.
    fn browser(redirect: &str, query: &str) -> String {
        let address = redirect
            .trim_start_matches("http://")
            .replace("localhost", "127.0.0.1");
        let mut stream = TcpStream::connect(address).unwrap();
        stream
            .write_all(format!("GET /?{query} HTTP/1.1\r\nHost: localhost\r\n\r\n").as_bytes())
            .unwrap();
        let mut answer = String::new();
        let _ = stream.read_to_string(&mut answer);
        answer
    }

    #[test]
    fn sign_in_exchanges_the_code_for_keys() {
        let (token_url, seen, _) = fake_token_server(vec![(
            200,
            r#"{"access_token":"kurz-1","refresh_token":"dauer-1","expires_in":3600,"token_type":"Bearer"}"#,
        )]);
        let (url, pending) = begin(
            OAuthProvider::Microsoft,
            test_endpoints(&token_url),
            app(),
            "kai@firma.example",
        )
        .unwrap();
        assert!(url.starts_with(
            "https://anmeldung.example/authorize?response_type=code&client_id=mail42-kennung&"
        ));
        assert_eq!(param(&url, "login_hint"), "kai@firma.example");
        assert_eq!(param(&url, "code_challenge_method"), "S256");
        assert!(param(&url, "scope").contains("IMAP.AccessAsUser.All"));
        let redirect = param(&url, "redirect_uri");
        assert!(redirect.starts_with("http://localhost:"));
        let state = param(&url, "state");
        let sent_challenge = param(&url, "code_challenge");

        let redirect2 = redirect.clone();
        let visitor = std::thread::spawn(move || {
            // Erst eine Nebenanfrage und eine fremde Antwort, die beide nicht zählen dürfen.
            assert!(browser(&redirect2, "").contains("404"));
            assert!(browser(&redirect2, "code=falsch&state=fremd")
                .contains("nicht zur laufenden Anmeldung"));
            browser(
                &redirect2,
                &format!("code=ein%2Fcode&state={}", url_encode(&state)),
            )
        });
        let tokens = finish(pending, Duration::from_secs(20)).unwrap();
        assert_eq!(tokens.access, "kurz-1");
        assert_eq!(tokens.refresh.as_deref(), Some("dauer-1"));
        assert!(visitor.join().unwrap().contains("Anmeldung abgeschlossen"));

        let form = seen.lock().unwrap()[0].clone();
        assert!(form.contains("grant_type=authorization_code"), "{form}");
        assert!(form.contains("code=ein%2Fcode"), "{form}");
        assert!(form.contains("client_id=mail42-kennung"), "{form}");
        assert!(!form.contains("client_secret"), "{form}");
        // Der Prüfwert passt zu dem, was im Browser angekündigt wurde (PKCE).
        let verifier = form
            .split('&')
            .find_map(|p| p.strip_prefix("code_verifier="))
            .unwrap();
        assert_eq!(challenge(verifier), sent_challenge);
    }

    #[test]
    fn refusal_and_cancel_are_reported() {
        let (url, pending) = begin(
            OAuthProvider::Google,
            test_endpoints("http://127.0.0.1:9/token"),
            ClientApp {
                id: "g".into(),
                secret: "s".into(),
            },
            "",
        )
        .unwrap();
        assert!(url.contains("access_type=offline"));
        let redirect = param(&url, "redirect_uri");
        let state = param(&url, "state");
        std::thread::spawn(move || {
            browser(&redirect, &format!("error=access_denied&state={state}"))
        });
        let error = finish(pending, Duration::from_secs(20)).unwrap_err();
        assert!(error.to_string().contains("abgelehnt"), "{error}");

        let (_, pending) = begin(
            OAuthProvider::Google,
            test_endpoints("http://127.0.0.1:9/token"),
            app(),
            "",
        )
        .unwrap();
        pending.cancelled.store(true, Ordering::Relaxed);
        assert!(finish(pending, Duration::from_secs(20))
            .unwrap_err()
            .to_string()
            .contains("abgebrochen"));

        let (_, pending) = begin(
            OAuthProvider::Google,
            test_endpoints("http://127.0.0.1:9/token"),
            app(),
            "",
        )
        .unwrap();
        assert!(finish(pending, Duration::from_millis(300))
            .unwrap_err()
            .to_string()
            .contains("nicht abgeschlossen"));

        assert!(begin(
            OAuthProvider::Google,
            test_endpoints("x"),
            ClientApp::default(),
            ""
        )
        .is_err());
    }

    #[test]
    fn short_lived_keys_are_renewed_and_reused() {
        let (token_url, seen, count) = fake_token_server(vec![
            (
                200,
                r#"{"access_token":"kurz-2","refresh_token":"dauer-2","expires_in":"3600"}"#,
            ),
            (
                400,
                r#"{"error":"invalid_grant","error_description":"AADSTS70008: abgelaufen.\r\nTrace ID: 123"}"#,
            ),
        ]);
        let dir = tempfile::tempdir().unwrap();
        let store = Mutex::new(Store::open(&dir.path().join("t.db")).unwrap());
        let id = 990_072;
        {
            let s = store.lock().unwrap();
            set_client_app(&s, OAuthProvider::Microsoft, &app()).unwrap();
            assert_eq!(client_app(&s, OAuthProvider::Microsoft), app());
            crate::secrets::set_password(&s, id, &pack_secret(OAuthProvider::Microsoft, "dauer-1"))
                .unwrap();
        }
        let scope = dir.path().to_string_lossy().to_string();
        let ends = |_| test_endpoints(&token_url);

        assert_eq!(
            credential(&store, &scope, id, &ends).unwrap(),
            Credential::Bearer("kurz-2".into())
        );
        // Der Anbieter hat den dauerhaften Schlüssel ausgetauscht: der neue liegt jetzt im Schlüsselbund.
        let saved = crate::secrets::password(&store.lock().unwrap(), id).unwrap();
        assert_eq!(
            unpack_secret(&saved),
            Some((OAuthProvider::Microsoft, "dauer-2".into()))
        );
        assert!(seen.lock().unwrap()[0].contains("refresh_token=dauer-1"));

        // Solange der kurzlebige Schlüssel gilt, wird nicht noch einmal gefragt.
        assert_eq!(
            credential(&store, &scope, id, &ends).unwrap(),
            Credential::Bearer("kurz-2".into())
        );
        assert_eq!(count.load(Ordering::SeqCst), 1);

        // Nach einem Widerruf kommt eine klare Meldung statt eines kryptischen Fehlers.
        forget(&scope, id);
        let error = credential(&store, &scope, id, &ends)
            .unwrap_err()
            .to_string();
        assert!(
            error.contains("neu anmelden") && !error.contains("Trace ID"),
            "{error}"
        );

        // Ein gewöhnliches Passwort bleibt ein Passwort.
        crate::secrets::set_password(&store.lock().unwrap(), id, "geheim").unwrap();
        assert_eq!(
            credential(&store, &scope, id, &ends).unwrap(),
            Credential::Password("geheim".into())
        );
        crate::secrets::delete_password(&store.lock().unwrap(), id);
    }

    #[test]
    fn xoauth2_answer_has_the_expected_form() {
        assert_eq!(
            xoauth2("kai@firma.example", "abc"),
            "user=kai@firma.example\x01auth=Bearer abc\x01\x01"
        );
        assert_eq!(url_decode("a%2Fb+c%zz%"), "a/b c%zz%");
        assert_eq!(url_encode("a/b c@d"), "a%2Fb%20c%40d");
    }
}
