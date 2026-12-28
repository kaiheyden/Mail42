//! Anhang-Ablage in eine eigene Cloud über WebDAV: Nextcloud, ownCloud, Strato HiDrive und alle anderen
//! WebDAV-Speicher (Kai 28.12.2026). Nur Adresse, Benutzer und (App-)Passwort, keine Registrierung bei einem
//! Anbieter. Alles liegt unter dem Ordner „Mail42“ in der angegebenen Adresse.

use std::sync::{Arc, Mutex};
use std::time::Duration;

use base64::Engine as _;

use crate::error::{Mail42Error, Result};
use crate::store::Store;

pub(crate) const SECRET_ID: i64 = -1_000_000_062;
pub(crate) const URL_SETTING: &str = "filing.dav_url";
pub(crate) const USER_SETTING: &str = "filing.dav_user";
const ROOT: &str = "Mail42";

pub(crate) fn connected(s: &Store) -> bool {
    !s.setting(URL_SETTING).unwrap_or_default().trim().is_empty()
        && crate::secrets::password(s, SECRET_ID).map(|p| !p.is_empty()).unwrap_or(false)
}

/// Aus „cloud.example.de“ oder einer Nextcloud-Adresse die WebDAV-Adresse machen.
pub(crate) fn normalize(url: &str, user: &str) -> String {
    let mut u = url.trim().trim_end_matches('/').to_string();
    if !u.starts_with("http://") && !u.starts_with("https://") {
        u = format!("https://{u}");
    }
    let low = u.to_lowercase();
    // Nextcloud/ownCloud: nur die Serveradresse angegeben → Dateien des Benutzers.
    if !low.contains("/remote.php") && !low.contains("webdav") && !low.contains("hidrive") && !low.contains("/dav") {
        u = format!("{u}/remote.php/dav/files/{}", encode(user.trim()));
    }
    // Strato HiDrive: webdav.hidrive.strato.com
    if low.ends_with("hidrive.strato.com") && !low.contains("webdav.") {
        u = "https://webdav.hidrive.strato.com".into();
    }
    u
}

fn encode(part: &str) -> String {
    let mut out = String::new();
    for b in part.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' | b'@' => out.push(b as char),
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

/// Ein Pfad wie „Klug/Rechnungen/Telekom“ als Adresse, jeder Teil sicher kodiert.
fn path_url(base: &str, path: &str) -> String {
    let mut u = format!("{}/{}", base.trim_end_matches('/'), ROOT);
    for part in path.split('/').filter(|p| !p.trim().is_empty()) {
        u.push('/');
        u.push_str(&encode(part.trim()));
    }
    u
}

pub(crate) struct Dav {
    base: String,
    auth: String,
    agent: ureq::Agent,
}

impl Dav {
    pub(crate) fn new(url: &str, user: &str, password: &str) -> Result<Dav> {
        let tls = native_tls::TlsConnector::new()
            .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
        Ok(Dav {
            base: url.trim_end_matches('/').to_string(),
            auth: format!(
                "Basic {}",
                base64::engine::general_purpose::STANDARD.encode(format!("{}:{}", user.trim(), password))
            ),
            agent: ureq::AgentBuilder::new()
                .user_agent(crate::USER_AGENT)
                .tls_connector(Arc::new(tls))
                .timeout(Duration::from_secs(120))
                .build(),
        })
    }

    pub(crate) fn open(store: &Mutex<Store>) -> Result<Dav> {
        let s = store.lock().unwrap_or_else(|p| p.into_inner());
        let url = s.setting(URL_SETTING).unwrap_or_default();
        let user = s.setting(USER_SETTING).unwrap_or_default();
        let password = crate::secrets::password(&s, SECRET_ID).unwrap_or_default();
        if url.trim().is_empty() || password.is_empty() {
            return Err(Mail42Error::InvalidInput("Die Cloud (WebDAV) ist nicht verbunden.".into()));
        }
        Dav::new(&url, &user, &password)
    }

    fn call(&self, method: &str, url: &str, headers: &[(&str, &str)], body: Option<&[u8]>) -> Result<u16> {
        let mut r = self.agent.request(method, url).set("Authorization", &self.auth);
        for (k, v) in headers {
            r = r.set(k, v);
        }
        let result = match body {
            Some(b) => r.send_bytes(b),
            None => r.call(),
        };
        match result {
            Ok(resp) => Ok(resp.status()),
            Err(ureq::Error::Status(401, _)) => Err(Mail42Error::Authentication(
                "Die Cloud hat Benutzer oder Passwort abgelehnt. Bitte neu verbinden.".into(),
            )),
            Err(ureq::Error::Status(code, _)) => Ok(code),
            Err(ureq::Error::Transport(t)) => Err(Mail42Error::Connection(format!("Die Cloud ist nicht erreichbar ({t})"))),
        }
    }

    /// Prüft die Verbindung und legt „Mail42“ an.
    pub(crate) fn check(&self) -> Result<()> {
        let code = self.call("PROPFIND", &self.base, &[("Depth", "0")], None)?;
        if code == 404 {
            return Err(Mail42Error::InvalidInput("Unter dieser Adresse ist kein WebDAV-Speicher.".into()));
        }
        if !(200..300).contains(&code) {
            return Err(Mail42Error::Connection(format!("Die Cloud meldet {code}. Bitte die Adresse prüfen.")));
        }
        self.folder("")?;
        Ok(())
    }

    /// Legt den Ordner (und alle darüber) an, wenn es ihn noch nicht gibt.
    fn folder(&self, path: &str) -> Result<()> {
        let mut sofar = String::new();
        let parts: Vec<&str> = std::iter::once("").chain(path.split('/').filter(|p| !p.trim().is_empty())).collect();
        for part in parts {
            if !part.is_empty() {
                if !sofar.is_empty() {
                    sofar.push('/');
                }
                sofar.push_str(part);
            }
            let code = self.call("MKCOL", &format!("{}/", path_url(&self.base, &sofar)), &[], None)?;
            // 201 angelegt, 405 gibt es schon.
            if !(code == 201 || code == 405 || (200..300).contains(&code)) {
                return Err(Mail42Error::Storage(format!("Ordner „{sofar}“ lässt sich in der Cloud nicht anlegen ({code}).")));
            }
        }
        Ok(())
    }

    /// Lädt hoch, ohne etwas zu überschreiben. Gibt die Adresse der Datei zurück.
    pub(crate) fn upload(&self, folder: &str, name: &str, mime: &str, data: &[u8]) -> Result<String> {
        self.folder(folder)?;
        let (stem, ext) = match name.rsplit_once('.') {
            Some((s, e)) => (s.to_string(), format!(".{e}")),
            None => (name.to_string(), String::new()),
        };
        for n in 1..200 {
            let file = if n == 1 { name.to_string() } else { format!("{stem} ({n}){ext}") };
            let url = format!("{}/{}", path_url(&self.base, folder), encode(&file));
            let mime = if mime.is_empty() { "application/octet-stream" } else { mime };
            let code = self.call("PUT", &url, &[("If-None-Match", "*"), ("Content-Type", mime)], Some(data))?;
            match code {
                200..=299 => return Ok(url),
                412 => continue,
                507 => return Err(Mail42Error::Storage("Die Cloud ist voll.".into())),
                _ => return Err(Mail42Error::Storage(format!("Die Cloud meldet {code} beim Hochladen von „{file}“."))),
            }
        }
        Err(Mail42Error::Storage(format!("„{name}“ gibt es in der Cloud zu oft.")))
    }

    pub(crate) fn move_to(&self, url: &str, folder: &str) -> Result<String> {
        self.folder(folder)?;
        let name = url.rsplit('/').next().unwrap_or_default().to_string();
        let target = format!("{}/{}", path_url(&self.base, folder), name);
        if target == url {
            return Ok(target);
        }
        let code = self.call("MOVE", url, &[("Destination", &target), ("Overwrite", "F")], None)?;
        if (200..300).contains(&code) {
            Ok(target)
        } else {
            Err(Mail42Error::Storage(format!("Die Cloud meldet {code} beim Verschieben.")))
        }
    }

    pub(crate) fn delete(&self, url: &str) -> Result<()> {
        let code = self.call("DELETE", url, &[], None)?;
        if (200..300).contains(&code) || code == 404 {
            Ok(())
        } else {
            Err(Mail42Error::Storage(format!("Die Cloud meldet {code} beim Löschen.")))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn addresses_become_webdav_urls() {
        assert_eq!(normalize("cloud.example.org", "kai"), "https://cloud.example.org/remote.php/dav/files/kai");
        assert_eq!(
            normalize("https://cloud.example.org/remote.php/dav/files/kai/", "kai"),
            "https://cloud.example.org/remote.php/dav/files/kai"
        );
        assert_eq!(normalize("hidrive.strato.com", "kai"), "https://webdav.hidrive.strato.com");
        assert_eq!(path_url("https://x/dav", "Klug/Rechnungen/A B"), "https://x/dav/Mail42/Klug/Rechnungen/A%20B");
    }

    /// Gegen einen echten WebDAV-Server: M42_DAV_TEST="url|benutzer|passwort" cargo test -- --ignored live_webdav
    #[test]
    #[ignore]
    fn live_webdav_upload_move_delete() {
        let Ok(spec) = std::env::var("M42_DAV_TEST") else { return };
        let p: Vec<&str> = spec.split('|').collect();
        let d = Dav::new(p[0], p[1], p[2]).unwrap();
        d.check().unwrap();
        let a = d.upload("Klug/Rechnungen", "R 1.pdf", "application/pdf", b"eins").unwrap();
        let b = d.upload("Klug/Rechnungen", "R 1.pdf", "application/pdf", b"zwei").unwrap();
        assert!(a.ends_with("R%201.pdf") && b.ends_with("R%201%20%282%29.pdf"), "{a} {b}");
        let m = d.move_to(&b, "Klug/Sonstiges").unwrap();
        assert!(m.contains("/Klug/Sonstiges/"), "{m}");
        d.delete(&m).unwrap();
        assert!(Dav::new(p[0], p[1], "falsch").unwrap().check().is_err());
    }
}
