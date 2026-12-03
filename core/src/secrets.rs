//! Passwörter und Anmelde-Schlüssel liegen im Schlüsselbund des Betriebssystems
//! (Windows: Anmeldeinformationsverwaltung, Mac: Schlüsselbund), nie in der Datenbank.
//! Nur auf Linux (Entwicklung, automatische Tests) gibt es einen Ersatzspeicher.

use crate::error::{Mail42Error, Result};
use crate::store::Store;

const SERVICE: &str = "Mail42";

/// Windows nimmt pro Eintrag nur gut 1200 Zeichen an. Die Anmelde-Schlüssel von Microsoft sind länger,
/// deshalb werden lange Werte auf mehrere Einträge verteilt.
const PART: usize = 1000;
const PARTS_MARK: &str = "mail42-teile:";

fn key(account_id: i64) -> String {
    format!("account-{account_id}")
}

/// Was schon einmal aus dem Schlüsselbund gelesen wurde, bleibt bis zum Beenden im Speicher.
/// Sonst fragt der Mac bei jedem Abruf für jedes Konto neu nach dem Schlüsselbund, und jeder
/// Abruf kostet einen Gang zum Betriebssystem. `None` heißt: nachgesehen, es gibt keinen Eintrag.
#[cfg(any(windows, target_os = "macos"))]
fn cache() -> std::sync::MutexGuard<'static, std::collections::HashMap<String, Option<String>>> {
    use std::collections::HashMap;
    use std::sync::{Mutex, OnceLock};
    static CACHE: OnceLock<Mutex<HashMap<String, Option<String>>>> = OnceLock::new();
    CACHE
        .get_or_init(|| Mutex::new(HashMap::new()))
        .lock()
        .unwrap_or_else(|e| e.into_inner())
}

#[cfg(any(windows, target_os = "macos"))]
fn raw_set(_store: &Store, key: &str, value: Option<&str>) -> Result<()> {
    let entry =
        keyring::Entry::new(SERVICE, key).map_err(|e| Mail42Error::Credentials(e.to_string()))?;
    match value {
        Some(v) => {
            let done = entry
                .set_password(v)
                .map_err(|e| Mail42Error::Credentials(e.to_string()));
            match done {
                Ok(()) => cache().insert(key.to_string(), Some(v.to_string())),
                // Unklar, was jetzt im Schlüsselbund steht: beim nächsten Lesen neu nachsehen.
                Err(_) => cache().remove(key),
            };
            done
        }
        None => {
            let _ = entry.delete_credential();
            cache().insert(key.to_string(), None);
            Ok(())
        }
    }
}

#[cfg(any(windows, target_os = "macos"))]
fn raw_get(_store: &Store, key: &str) -> Option<String> {
    if let Some(known) = cache().get(key) {
        return known.clone();
    }
    match keyring::Entry::new(SERVICE, key).and_then(|e| e.get_password()) {
        Ok(v) => {
            cache().insert(key.to_string(), Some(v.clone()));
            Some(v)
        }
        Err(keyring::Error::NoEntry) => {
            cache().insert(key.to_string(), None);
            None
        }
        // Abgelehnt oder Schlüsselbund gesperrt: nicht merken, später noch einmal fragen.
        Err(_) => None,
    }
}

#[cfg(not(any(windows, target_os = "macos")))]
fn raw_set(store: &Store, key: &str, value: Option<&str>) -> Result<()> {
    let _ = SERVICE;
    store.set_dev_secret(key, value)
}

#[cfg(not(any(windows, target_os = "macos")))]
fn raw_get(store: &Store, key: &str) -> Option<String> {
    store.dev_secret(key)
}

fn part_count(head: &str) -> Option<usize> {
    head.strip_prefix(PARTS_MARK)?.parse().ok()
}

pub(crate) fn set_password(store: &Store, account_id: i64, password: &str) -> Result<()> {
    let key = key(account_id);
    let old_parts = raw_get(store, &key)
        .and_then(|h| part_count(&h))
        .unwrap_or(0);
    let chars: Vec<char> = password.chars().collect();
    let parts = if chars.len() <= PART && !password.starts_with(PARTS_MARK) {
        raw_set(store, &key, Some(password))?;
        0
    } else {
        let chunks: Vec<String> = chars.chunks(PART).map(|c| c.iter().collect()).collect();
        for (i, chunk) in chunks.iter().enumerate() {
            raw_set(store, &format!("{key}-teil{i}"), Some(chunk))?;
        }
        raw_set(store, &key, Some(&format!("{PARTS_MARK}{}", chunks.len())))?;
        chunks.len()
    };
    for i in parts..old_parts {
        let _ = raw_set(store, &format!("{key}-teil{i}"), None);
    }
    Ok(())
}

pub(crate) fn password(store: &Store, account_id: i64) -> Result<String> {
    let missing = || Mail42Error::Credentials("Passwort nicht gefunden".into());
    let key = key(account_id);
    let head = raw_get(store, &key).ok_or_else(missing)?;
    match part_count(&head) {
        None => Ok(head),
        Some(n) => (0..n)
            .map(|i| raw_get(store, &format!("{key}-teil{i}")).ok_or_else(missing))
            .collect(),
    }
}

pub(crate) fn delete_password(store: &Store, account_id: i64) {
    let key = key(account_id);
    let parts = raw_get(store, &key)
        .and_then(|h| part_count(&h))
        .unwrap_or(0);
    for i in 0..parts {
        let _ = raw_set(store, &format!("{key}-teil{i}"), None);
    }
    let _ = raw_set(store, &key, None);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn long_secrets_survive_in_parts() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(&dir.path().join("t.db")).unwrap();
        // Unter Windows und auf dem Mac landet das im echten Schlüsselbund, deshalb eine Nummer, die kein Konto hat.
        set_password(&store, 990_071, "kurz").unwrap();
        assert_eq!(password(&store, 990_071).unwrap(), "kurz");

        let long: String = (0..3210)
            .map(|i| char::from(b'a' + (i % 26) as u8))
            .collect();
        set_password(&store, 990_071, &long).unwrap();
        assert_eq!(password(&store, 990_071).unwrap(), long);
        #[cfg(not(any(windows, target_os = "macos")))]
        assert!(store.dev_secret("account-990071-teil3").is_some());

        // Wird der Wert wieder kurz, bleiben keine Reste liegen.
        set_password(&store, 990_071, "wieder kurz").unwrap();
        assert_eq!(password(&store, 990_071).unwrap(), "wieder kurz");
        #[cfg(not(any(windows, target_os = "macos")))]
        assert!(store.dev_secret("account-990071-teil0").is_none());

        set_password(&store, 990_071, &long).unwrap();
        delete_password(&store, 990_071);
        assert!(password(&store, 990_071).is_err());
        #[cfg(not(any(windows, target_os = "macos")))]
        assert!(store.dev_secret("account-990071-teil1").is_none());
    }
}
