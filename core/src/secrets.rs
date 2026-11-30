//! Passwörter liegen im Schlüsselbund des Betriebssystems
//! (Windows: Anmeldeinformationsverwaltung, Mac: Schlüsselbund), nie in der Datenbank.
//! Nur auf Linux (Entwicklung, automatische Tests) gibt es einen Ersatzspeicher.

use crate::error::{Mail42Error, Result};
use crate::store::Store;

const SERVICE: &str = "Mail42";

fn key(account_id: i64) -> String {
    format!("account-{account_id}")
}

#[cfg(any(windows, target_os = "macos"))]
pub(crate) fn set_password(_store: &Store, account_id: i64, password: &str) -> Result<()> {
    keyring::Entry::new(SERVICE, &key(account_id))
        .and_then(|e| e.set_password(password))
        .map_err(|e| Mail42Error::Credentials(e.to_string()))
}

#[cfg(any(windows, target_os = "macos"))]
pub(crate) fn password(_store: &Store, account_id: i64) -> Result<String> {
    keyring::Entry::new(SERVICE, &key(account_id))
        .and_then(|e| e.get_password())
        .map_err(|e| Mail42Error::Credentials(format!("Passwort nicht gefunden ({e})")))
}

#[cfg(any(windows, target_os = "macos"))]
pub(crate) fn delete_password(_store: &Store, account_id: i64) {
    if let Ok(e) = keyring::Entry::new(SERVICE, &key(account_id)) {
        let _ = e.delete_credential();
    }
}

#[cfg(not(any(windows, target_os = "macos")))]
pub(crate) fn set_password(store: &Store, account_id: i64, password: &str) -> Result<()> {
    let _ = SERVICE;
    store.set_dev_secret(&key(account_id), Some(password))
}

#[cfg(not(any(windows, target_os = "macos")))]
pub(crate) fn password(store: &Store, account_id: i64) -> Result<String> {
    store
        .dev_secret(&key(account_id))
        .ok_or_else(|| Mail42Error::Credentials("Passwort nicht gefunden".into()))
}

#[cfg(not(any(windows, target_os = "macos")))]
pub(crate) fn delete_password(store: &Store, account_id: i64) {
    let _ = store.set_dev_secret(&key(account_id), None);
}
