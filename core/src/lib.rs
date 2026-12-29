//! Mail42 – gemeinsamer Kern.
//!
//! Alles, was nicht reine Darstellung ist, lebt hier: Konten, IMAP-Abgleich,
//! lokaler Speicher, Suche, Homescreen-Kacheln, Datumsformate und die
//! Design-Werte (Farben, Schriften, Abstände). Die nativen Oberflächen
//! (Windows: WinUI 3, später Mac: SwiftUI) rufen nur diese Schnittstelle auf.
//! Die Brücke in C# bzw. Swift wird mit UniFFI automatisch erzeugt.

uniffi::setup_scaffolding!();

/// So stellt sich Mail42 bei Servern vor. Manche Schutzfilter weisen Programme ohne erkennbaren Namen
/// (etwa „ureq/2.x“) mit 403 ab, noch bevor die eigentliche Anmeldung beginnt.
pub(crate) const USER_AGENT: &str = concat!(
    "Mail42/",
    env!("CARGO_PKG_VERSION"),
    " (Mailprogramm; +https://github.com/kaiheyden/Mail42)"
);

mod ai;
mod bimi;
mod bt_calendar;
mod bt_mail;
mod bt_suggest;
mod calendar;
mod chat;
mod chips;
mod clean;
mod ai_search;
mod cleanup;
mod compose;
mod contacts;
mod dav;
mod demo;
mod drive;
mod davstore;
mod drafts;
mod engine;
mod error;
mod filing;
mod format;
mod game;
mod home;
mod imap_sync;
mod mcp;
mod mcp_auth;
mod mime;
mod model;
mod oauth;
mod office;
mod order;
mod outbox;
#[cfg(test)]
mod perf;
#[allow(dead_code)]
mod pgp;
mod recipients;
mod rules;
mod safety;
mod search;
mod secrets;
mod settings;
mod sieve;
mod signature;
mod snippets;
mod store;
mod team;
mod textcheck;
mod theme;
mod threads;
mod unsubscribe;
mod update;
mod voice;

pub use ai_search::*;
pub use cleanup::*;
pub use rules::*;
pub use engine::MailEngine;
pub use filing::*;
pub use error::Mail42Error;
pub use model::*;
pub use settings::*;
pub use theme::*;
#[cfg(not(any(windows, target_os = "macos")))]
pub use secrets::{use_secret_vault, SecretVault};

/// Wohin „Fehler melden“ geht: beim Bauen aus dem Repo-Geheimnis MAIL42_BUG_ADDRESS eingesetzt
/// (die Adresse steht nicht im öffentlichen Code). Leer, wenn keine hinterlegt ist.
#[uniffi::export]
pub fn bug_report_address() -> String {
    option_env!("MAIL42_BUG_ADDRESS").map(|a| a.trim().to_string()).filter(|a| a.contains('@')).unwrap_or_default()
}

/// Versionsnummer des Kerns, z. B. für den „Über Mail42“-Dialog.
#[uniffi::export]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}
