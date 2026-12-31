//! Google Drive für die Anhang-Ablage (Kai, 13.12.2026).
//!
//! Mail42 meldet sich mit der Berechtigung `drive.file` an: Es sieht und ändert nur Ordner und Dateien,
//! die es selbst angelegt hat, nie den Rest von Drive. Dafür verlangt Google keine teure Prüfung der App.
//! Alles landet unter einem eigenen Ordner „Mail42“. Den darf man in Drive verschieben, wohin man will:
//! Der Zugriff hängt an den Dateien, nicht am Ort.

use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, SystemTime};

use crate::error::{Mail42Error, Result};
use crate::model::OAuthProvider;
use crate::oauth;
use crate::store::Store;

/// Unter dieser Nummer liegt der dauerhafte Drive-Schlüssel im Schlüsselbund (getrennt vom Mailkonto).
pub(crate) const SECRET_ID: i64 = -1_000_000_061;
/// Mit welchem Google-Konto Drive verbunden ist (nur zur Anzeige).
pub(crate) const EMAIL_SETTING: &str = "filing.drive_email";
/// Kennung des Ordners „Mail42“ in Drive.
const ROOT_SETTING: &str = "filing.drive_root";
/// Nur für Tests: andere Adresse statt Google.
pub(crate) const API_SETTING: &str = "filing.drive_api";
pub(crate) const ROOT_NAME: &str = "Mail42";
const FOLDER_MIME: &str = "application/vnd.google-apps.folder";

pub(crate) fn endpoints() -> oauth::Endpoints {
    let mut e = oauth::endpoints(OAuthProvider::Google);
    e.scope = "https://www.googleapis.com/auth/drive.file";
    e
}

fn api(store: &Store) -> String {
    store
        .setting(API_SETTING)
        .filter(|a| !a.trim().is_empty())
        .unwrap_or_else(|| "https://www.googleapis.com".into())
        .trim_end_matches('/')
        .to_string()
}

pub(crate) fn connected(store: &Store) -> bool {
    crate::secrets::password(store, SECRET_ID)
        .map(|t| !t.trim().is_empty())
        .unwrap_or(false)
}

/// Kurzlebiger Schlüssel, bis kurz vor Ablauf wiederverwendet. (Datenordner → Schlüssel, gültig bis)
// Kai 28.12.2026: Uhrzeit statt Instant. Instant zählt auf Android die Schlafzeit des Telefons nicht mit,
// ein längst abgelaufener Schlüssel galt dann noch als gültig und Drive lehnte ab („neu verbinden“).
type Cache = Mutex<std::collections::HashMap<String, (String, SystemTime)>>;
fn cache() -> &'static Cache {
    static C: OnceLock<Cache> = OnceLock::new();
    C.get_or_init(|| Mutex::new(Default::default()))
}

pub(crate) fn forget(scope: &str) {
    cache().lock().unwrap().remove(scope);
}

/// Verbindung zu Drive: Adresse und gültiger Schlüssel.
pub(crate) struct Drive {
    api: String,
    token: String,
    agent: ureq::Agent,
}

impl Drive {
    /// `scope` unterscheidet Datenordner (Tests). Holt sich bei Bedarf einen frischen Schlüssel.
    pub(crate) fn open(store: &Mutex<Store>, scope: &str) -> Result<Drive> {
        let (refresh_token, app, api) = {
            let s = store.lock().unwrap_or_else(|p| p.into_inner());
            let token = crate::secrets::password(&s, SECRET_ID).unwrap_or_default();
            (token, oauth::client_app(&s, OAuthProvider::Google), api(&s))
        };
        if refresh_token.trim().is_empty() {
            return Err(Mail42Error::InvalidInput(
                "Google Drive ist nicht verbunden. Das geht unter Einstellungen › Anhänge ablegen.".into(),
            ));
        }
        let cached = cache()
            .lock()
            .unwrap()
            .get(scope)
            .filter(|(_, until)| SystemTime::now() < *until)
            .map(|(t, _)| t.clone());
        let token = match cached {
            Some(t) => t,
            None => {
                let tokens = if refresh_token.starts_with("test:") {
                    // Tests ohne Google: der Schlüssel steht direkt da.
                    oauth::Tokens { access: refresh_token[5..].to_string(), refresh: None, expires_in: 3600 }
                } else {
                    oauth::refresh(&endpoints(), &app, &refresh_token)?
                };
                if let Some(new) = tokens.refresh.as_deref().filter(|n| *n != refresh_token) {
                    let s = store.lock().unwrap_or_else(|p| p.into_inner());
                    crate::secrets::set_password(&s, SECRET_ID, new)?;
                }
                let valid = Duration::from_secs(tokens.expires_in.saturating_sub(120));
                cache()
                    .lock()
                    .unwrap()
                    .insert(scope.to_string(), (tokens.access.clone(), SystemTime::now() + valid));
                tokens.access
            }
        };
        let tls = native_tls::TlsConnector::new()
            .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
        let agent = ureq::AgentBuilder::new()
            .user_agent(crate::USER_AGENT)
            .tls_connector(Arc::new(tls))
            .timeout(Duration::from_secs(120))
            .build();
        Ok(Drive { api, token, agent })
    }

    fn auth(&self) -> String {
        format!("Bearer {}", self.token)
    }

    fn fail(e: ureq::Error, what: &str) -> Mail42Error {
        match e {
            ureq::Error::Status(401 | 403, r) => {
                let text = r.into_string().unwrap_or_default();
                if text.contains("accessNotConfigured") || text.contains("has not been used") {
                    Mail42Error::Authentication(
                        "Google Drive ist im Google-Projekt noch nicht eingeschaltet (Drive API).".into(),
                    )
                } else if text.contains("ateLimitExceeded") || text.contains("quotaExceeded") && !text.contains("storageQuota") {
                    // Zu viele Anfragen auf einmal: später einfach noch einmal, die Verbindung ist in Ordnung.
                    Mail42Error::Connection("Google Drive bremst gerade, es geht gleich weiter.".into())
                } else if text.contains("storageQuotaExceeded") {
                    Mail42Error::Storage("Google Drive ist voll.".into())
                } else {
                    Mail42Error::Authentication(
                        "Google Drive hat den Zugriff abgelehnt. Bitte Drive neu verbinden.".into(),
                    )
                }
            }
            ureq::Error::Status(404, _) => Mail42Error::NotFound(what.into()),
            ureq::Error::Status(code, r) => Mail42Error::Storage(format!(
                "Google Drive meldet {code} bei „{what}“: {}",
                r.into_string().unwrap_or_default().chars().take(200).collect::<String>()
            )),
            ureq::Error::Transport(t) => {
                Mail42Error::Connection(format!("Google Drive ist nicht erreichbar ({t})"))
            }
        }
    }

    fn json(r: ureq::Response) -> serde_json::Value {
        serde_json::from_str(&r.into_string().unwrap_or_default()).unwrap_or_default()
    }

    /// E-Mail-Adresse des verbundenen Google-Kontos.
    pub(crate) fn email(&self) -> Result<String> {
        let r = self
            .agent
            .get(&format!("{}/drive/v3/about?fields=user", self.api))
            .set("Authorization", &self.auth())
            .call()
            .map_err(|e| Self::fail(e, "Konto"))?;
        let v = Self::json(r);
        Ok(v["user"]["emailAddress"].as_str().unwrap_or("").to_string())
    }

    /// Einen Ordner anlegen und seine Kennung liefern.
    pub(crate) fn create_folder(&self, name: &str, parent: Option<&str>) -> Result<String> {
        let mut body = serde_json::json!({ "name": name, "mimeType": FOLDER_MIME });
        if let Some(p) = parent {
            body["parents"] = serde_json::json!([p]);
        }
        let r = self
            .agent
            .post(&format!("{}/drive/v3/files?fields=id", self.api))
            .set("Authorization", &self.auth())
            .set("Content-Type", "application/json; charset=UTF-8")
            .send_string(&body.to_string())
            .map_err(|e| Self::fail(e, name))?;
        Self::json(r)["id"]
            .as_str()
            .map(str::to_string)
            .ok_or_else(|| Mail42Error::Storage("Google Drive hat keinen Ordner angelegt.".into()))
    }

    /// Gibt es den Ordner noch (und liegt er nicht im Papierkorb)?
    pub(crate) fn exists(&self, id: &str) -> Result<bool> {
        match self
            .agent
            .get(&format!("{}/drive/v3/files/{id}?fields=id,trashed", self.api))
            .set("Authorization", &self.auth())
            .call()
        {
            Ok(r) => Ok(!Self::json(r)["trashed"].as_bool().unwrap_or(false)),
            Err(ureq::Error::Status(404, _)) => Ok(false),
            Err(e) => Err(Self::fail(e, "Ordner")),
        }
    }

    /// Eine Datei hochladen (in einem Stück, Anhänge sind selten größer als einige MB).
    pub(crate) fn upload(&self, name: &str, mime: &str, data: &[u8], parent: &str) -> Result<String> {
        let boundary = format!("mail42-{}", oauth::random_token(12)?);
        let meta = serde_json::json!({ "name": name, "parents": [parent] }).to_string();
        let mime = if mime.trim().is_empty() || !mime.contains('/') { "application/octet-stream" } else { mime };
        let mut body = Vec::with_capacity(data.len() + 512);
        body.extend_from_slice(
            format!("--{boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n{meta}\r\n--{boundary}\r\nContent-Type: {mime}\r\n\r\n")
                .as_bytes(),
        );
        body.extend_from_slice(data);
        body.extend_from_slice(format!("\r\n--{boundary}--\r\n").as_bytes());
        let r = self
            .agent
            .post(&format!("{}/upload/drive/v3/files?uploadType=multipart&fields=id", self.api))
            .set("Authorization", &self.auth())
            .set("Content-Type", &format!("multipart/related; boundary={boundary}"))
            .send_bytes(&body)
            .map_err(|e| Self::fail(e, name))?;
        Self::json(r)["id"]
            .as_str()
            .map(str::to_string)
            .ok_or_else(|| Mail42Error::Storage("Google Drive hat die Datei nicht angenommen.".into()))
    }

    /// Datei in einen anderen Ordner verschieben.
    pub(crate) fn move_file(&self, id: &str, to: &str) -> Result<()> {
        let r = self
            .agent
            .get(&format!("{}/drive/v3/files/{id}?fields=parents", self.api))
            .set("Authorization", &self.auth())
            .call()
            .map_err(|e| Self::fail(e, "Datei"))?;
        let old: Vec<String> = Self::json(r)["parents"]
            .as_array()
            .map(|a| a.iter().filter_map(|p| p.as_str().map(str::to_string)).collect())
            .unwrap_or_default();
        self.agent
            .request(
                "PATCH",
                &format!(
                    "{}/drive/v3/files/{id}?addParents={to}&removeParents={}&fields=id",
                    self.api,
                    old.join(",")
                ),
            )
            .set("Authorization", &self.auth())
            .set("Content-Type", "application/json; charset=UTF-8")
            .send_string(&serde_json::json!({}).to_string())
            .map_err(|e| Self::fail(e, "Datei"))?;
        Ok(())
    }

    /// Datei löschen (in den Papierkorb von Drive, dort 30 Tage wiederherstellbar).
    pub(crate) fn trash(&self, id: &str) -> Result<()> {
        match self
            .agent
            .request("PATCH", &format!("{}/drive/v3/files/{id}?fields=id", self.api))
            .set("Authorization", &self.auth())
            .set("Content-Type", "application/json; charset=UTF-8")
            .send_string(&serde_json::json!({ "trashed": true }).to_string())
        {
            Ok(_) | Err(ureq::Error::Status(404, _)) => Ok(()),
            Err(e) => Err(Self::fail(e, "Datei")),
        }
    }
}

/// Kennung des Ordners `path` („Rechnungen/Denfeld“) unter „Mail42“, bei Bedarf angelegt. Die Kennungen
/// merkt sich Mail42; ist ein gemerkter Ordner in Drive gelöscht worden, wird er neu angelegt.
pub(crate) fn folder_id(drive: &Drive, store: &Mutex<Store>, path: &str) -> Result<String> {
    let lock = || store.lock().unwrap_or_else(|p| p.into_inner());
    let cached = |key: &str| -> Option<String> {
        lock()
            .conn
            .query_row("SELECT id FROM drive_folders WHERE path=?1", [key], |r| r.get(0))
            .ok()
    };
    let remember = |key: &str, id: &str| {
        let _ = lock().conn.execute(
            "INSERT OR REPLACE INTO drive_folders(path, id) VALUES(?1, ?2)",
            [key, id],
        );
    };
    // Den Wurzelordner einmal je Sitzung prüfen: Hat ihn jemand gelöscht, fängt alles neu an.
    let mut root = lock().setting(ROOT_SETTING).unwrap_or_default();
    if !root.is_empty() && !checked_root(&root) {
        if drive.exists(&root)? {
            mark_root_checked(&root);
        } else {
            root.clear();
            let _ = lock().conn.execute("DELETE FROM drive_folders", []);
        }
    }
    if root.is_empty() {
        root = drive.create_folder(ROOT_NAME, None)?;
        lock().set_setting(ROOT_SETTING, &root)?;
        mark_root_checked(&root);
    }
    let mut parent = root;
    let mut key = String::new();
    for part in path.split('/').filter(|p| !p.trim().is_empty()) {
        if !key.is_empty() {
            key.push('/');
        }
        key.push_str(part);
        parent = match cached(&key) {
            Some(id) => id,
            None => {
                let id = drive.create_folder(part, Some(&parent))?;
                remember(&key, &id);
                id
            }
        };
    }
    Ok(parent)
}

/// Ein gemerkter Unterordner ist in Drive verschwunden: vergessen, beim nächsten Mal neu anlegen.
pub(crate) fn forget_folders(store: &Mutex<Store>) {
    let s = store.lock().unwrap_or_else(|p| p.into_inner());
    let _ = s.conn.execute("DELETE FROM drive_folders", []);
    let _ = s.delete_setting(ROOT_SETTING);
    ROOT_OK.lock().unwrap().clear();
}

static ROOT_OK: Mutex<Vec<String>> = Mutex::new(Vec::new());
fn checked_root(id: &str) -> bool {
    ROOT_OK.lock().unwrap().iter().any(|r| r == id)
}
fn mark_root_checked(id: &str) {
    ROOT_OK.lock().unwrap().push(id.to_string());
}

/// Link zum Öffnen der Datei im Browser bzw. in der Drive-App.
pub(crate) fn link(id: &str) -> String {
    if id.is_empty() {
        String::new()
    } else {
        format!("https://drive.google.com/file/d/{id}/view")
    }
}

/// Alles zur Verbindung vergessen (Abmelden).
pub(crate) fn disconnect(store: &Mutex<Store>, scope: &str) {
    {
        let s = store.lock().unwrap_or_else(|p| p.into_inner());
        crate::secrets::delete_password(&s, SECRET_ID);
        let _ = s.delete_setting(EMAIL_SETTING);
    }
    forget_folders(store);
    forget(scope);
}
