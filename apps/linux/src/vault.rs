//! Passwörter und Anmelde-Schlüssel im Schlüsselbund des Desktops (Secret Service, unter Zorin der
//! GNOME-Schlüsselbund). Ist keiner erreichbar, nimmt der Kern seinen Ersatzspeicher.

use mail42_core::SecretVault;

use std::collections::HashMap;
use std::sync::Mutex;

/// Was einmal gelesen wurde, bleibt bis zum Beenden im Speicher: jeder Abruf wäre sonst ein Gang
/// zum Schlüsselbund-Dienst, und der Kern fragt bei jedem Abgleich nach dem Passwort.
#[derive(Default)]
pub struct DesktopVault {
    known: Mutex<HashMap<String, Option<String>>>,
}

impl SecretVault for DesktopVault {
    fn get(&self, service: &str, key: &str) -> Result<Option<String>, String> {
        if let Some(v) = self.known.lock().unwrap().get(key) {
            return Ok(v.clone());
        }
        let entry = keyring::Entry::new(service, key).map_err(|e| e.to_string())?;
        let v = match entry.get_password() {
            Ok(v) => Some(v),
            Err(keyring::Error::NoEntry) => None,
            Err(e) => return Err(e.to_string()),
        };
        self.known.lock().unwrap().insert(key.to_string(), v.clone());
        Ok(v)
    }

    fn set(&self, service: &str, key: &str, value: Option<&str>) -> Result<(), String> {
        let entry = keyring::Entry::new(service, key).map_err(|e| e.to_string())?;
        let done = match value {
            Some(v) => entry.set_password(v).map_err(|e| e.to_string()),
            None => match entry.delete_credential() {
                Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
                Err(e) => Err(e.to_string()),
            },
        };
        let mut known = self.known.lock().unwrap();
        match &done {
            Ok(()) => known.insert(key.to_string(), value.map(str::to_string)),
            Err(_) => known.remove(key),
        };
        done
    }
}
