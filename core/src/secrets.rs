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

/// Was schon einmal aus der Anmeldeinformationsverwaltung gelesen wurde, bleibt bis zum Beenden im Speicher.
/// Jeder Abruf kostet sonst einen Gang zum Betriebssystem. `None` heißt: nachgesehen, es gibt keinen Eintrag.
#[cfg(windows)]
fn cache() -> std::sync::MutexGuard<'static, std::collections::HashMap<String, Option<String>>> {
    use std::collections::HashMap;
    use std::sync::{Mutex, OnceLock};
    static CACHE: OnceLock<Mutex<HashMap<String, Option<String>>>> = OnceLock::new();
    CACHE
        .get_or_init(|| Mutex::new(HashMap::new()))
        .lock()
        .unwrap_or_else(|e| e.into_inner())
}

#[cfg(windows)]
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

#[cfg(windows)]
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

/// Mac: alle Geheimnisse in **einem** Schlüsselbund-Eintrag („Mail42 Tresor“).
///
/// Der Mac fragt für jeden Eintrag einzeln, ob Mail42 ihn lesen darf. Mit einem Eintrag pro Konto,
/// pro Teil eines langen Anmelde-Schlüssels, pro PGP-Schlüssel und pro Kalender kamen so viele Fragen
/// zusammen. Der Tresor kommt mit einer einzigen Frage aus, und weil Mail42 ihn selbst anlegt und
/// immer gleich signiert ist, fragt der Mac danach gar nicht mehr, auch nicht nach Updates.
///
/// Alte einzelne Einträge werden beim ersten Lesen in den Tresor übernommen (dafür fragt der Mac
/// ein letztes Mal je Eintrag) und danach nicht mehr angefasst. Gelöschtes bleibt im Tresor als
/// „gelöscht“ vermerkt, damit kein alter Eintrag wieder auflebt.
#[cfg(target_os = "macos")]
const VAULT: &str = "tresor";

#[cfg(target_os = "macos")]
fn vault_entry() -> Option<keyring::Entry> {
    keyring::Entry::new(SERVICE, VAULT).ok()
}

/// Lädt den Tresor beim ersten Zugriff in den Speicher. Danach wird nur noch geschrieben.
#[cfg(target_os = "macos")]
fn vault(
) -> std::sync::MutexGuard<'static, Option<std::collections::HashMap<String, Option<String>>>> {
    use std::collections::HashMap;
    use std::sync::{Mutex, OnceLock};
    static VAULT_CACHE: OnceLock<Mutex<Option<HashMap<String, Option<String>>>>> = OnceLock::new();
    let mut guard = VAULT_CACHE
        .get_or_init(|| Mutex::new(None))
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    if guard.is_none() {
        match vault_entry().map(|e| e.get_password()) {
            Some(Ok(text)) => {
                *guard = Some(serde_json::from_str(&text).unwrap_or_default());
            }
            Some(Err(keyring::Error::NoEntry)) => *guard = Some(HashMap::new()),
            // Abgelehnt oder gesperrt: nichts merken, beim nächsten Zugriff noch einmal versuchen.
            _ => {}
        }
    }
    guard
}

#[cfg(target_os = "macos")]
fn vault_save(map: &std::collections::HashMap<String, Option<String>>) -> Result<()> {
    let text = serde_json::to_string(map).map_err(|e| Mail42Error::Credentials(e.to_string()))?;
    vault_entry()
        .ok_or_else(|| Mail42Error::Credentials("Schlüsselbund nicht erreichbar".into()))?
        .set_password(&text)
        .map_err(|e| Mail42Error::Credentials(e.to_string()))
}

#[cfg(target_os = "macos")]
fn raw_set(_store: &Store, key: &str, value: Option<&str>) -> Result<()> {
    let mut guard = vault();
    let map = guard.as_mut().ok_or_else(|| {
        Mail42Error::Credentials("Der Schlüsselbund hat den Zugriff abgelehnt".into())
    })?;
    let before = map.insert(key.to_string(), value.map(str::to_string));
    let saved = vault_save(map);
    if saved.is_err() {
        // Nicht gespeichert: den alten Stand wiederherstellen.
        match before {
            Some(old) => map.insert(key.to_string(), old),
            None => map.remove(key),
        };
    }
    saved
}

#[cfg(target_os = "macos")]
fn raw_get(_store: &Store, key: &str) -> Option<String> {
    let mut guard = vault();
    let map = guard.as_mut()?;
    if let Some(known) = map.get(key) {
        return known.clone();
    }
    // Noch nicht im Tresor: einen alten einzelnen Eintrag übernehmen, falls es ihn gibt.
    match keyring::Entry::new(SERVICE, key).and_then(|e| e.get_password()) {
        Ok(v) => {
            map.insert(key.to_string(), Some(v.clone()));
            let _ = vault_save(map);
            Some(v)
        }
        Err(keyring::Error::NoEntry) => {
            map.insert(key.to_string(), None);
            let _ = vault_save(map);
            None
        }
        Err(_) => None,
    }
}

/// Ein Schlüsselbund, den eine App von außen einsetzt (die Linux-App: GNOME-Schlüsselbund).
/// Ohne ihn bleibt es beim Ersatzspeicher in der Datenbank (Android, automatische Tests).
pub trait SecretVault: Send + Sync {
    /// Wert lesen. `Err` heißt: Schlüsselbund nicht erreichbar.
    fn get(&self, service: &str, key: &str) -> std::result::Result<Option<String>, String>;
    /// Wert setzen (`None` löscht ihn).
    fn set(&self, service: &str, key: &str, value: Option<&str>) -> std::result::Result<(), String>;
}

#[cfg(not(any(windows, target_os = "macos")))]
static VAULT: std::sync::OnceLock<Box<dyn SecretVault>> = std::sync::OnceLock::new();

/// Setzt den Schlüsselbund der App, einmal beim Start und vor dem ersten Konto.
#[cfg(not(any(windows, target_os = "macos")))]
pub fn use_secret_vault(vault: Box<dyn SecretVault>) {
    let _ = VAULT.set(vault);
}

#[cfg(not(any(windows, target_os = "macos")))]
fn raw_set(store: &Store, key: &str, value: Option<&str>) -> Result<()> {
    if let Some(vault) = VAULT.get() {
        if vault.set(SERVICE, key, value).is_ok() {
            // Ein alter Wert aus dem Ersatzspeicher darf nicht liegen bleiben.
            let _ = store.set_dev_secret(key, None);
            return Ok(());
        }
    }
    store.set_dev_secret(key, value)
}

#[cfg(not(any(windows, target_os = "macos")))]
fn raw_get(store: &Store, key: &str) -> Option<String> {
    if let Some(vault) = VAULT.get() {
        if let Ok(Some(v)) = vault.get(SERVICE, key) {
            return Some(v);
        }
    }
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
