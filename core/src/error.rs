/// Fehler, die an die Oberfläche gehen. Die Texte sind deutsch und so
/// formuliert, dass die Oberfläche sie direkt anzeigen kann.
#[derive(Debug, thiserror::Error, uniffi::Error)]
#[uniffi(flat_error)]
pub enum Mail42Error {
    #[error("Lokaler Speicher: {0}")]
    Storage(String),
    #[error("Verbindung fehlgeschlagen: {0}")]
    Connection(String),
    #[error("Anmeldung fehlgeschlagen: {0}")]
    Authentication(String),
    #[error("Nicht gefunden: {0}")]
    NotFound(String),
    #[error("Ungültige Eingabe: {0}")]
    InvalidInput(String),
    #[error("Zugangsdaten: {0}")]
    Credentials(String),
}

impl From<rusqlite::Error> for Mail42Error {
    fn from(e: rusqlite::Error) -> Self {
        Mail42Error::Storage(e.to_string())
    }
}

pub type Result<T> = std::result::Result<T, Mail42Error>;
