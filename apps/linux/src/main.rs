//! Mail42 für Linux: GTK 4 und libadwaita über dem gemeinsamen Rust-Kern.
//!
//! Vorbild ist die Android-App (der neueste Stand): schwarzer Streifen oben, schwarze Seitenleiste,
//! Liste und Lesebereich nebeneinander wie auf dem Tablet, Startseite mit Deep Thought.

mod accounts;
mod app;
mod bigthought;
mod calendar;
mod compose;
mod css;
mod filing;
mod format;
mod home;
mod intro;
mod mail;
mod reader;
mod settings;
mod smooth;
mod util;
mod vault;

use adw::prelude::*;
use gtk::{gio, glib};

pub const APP_ID: &str = "de.klug.Mail42";
pub const VERSION: &str = match option_env!("MAIL42_VERSION") {
    Some(v) => v,
    None => env!("CARGO_PKG_VERSION"),
};

/// Startoptionen (für Tests und Bildschirmfotos im automatischen Bau).
#[derive(Default, Clone)]
pub struct Launch {
    /// Eigenes Datenverzeichnis mit Demo-Postfach.
    pub demo: bool,
    /// Gleich diese Ansicht zeigen: intro, home, mail, reader, compose, settings, calendar, bigthought, account.
    pub view: String,
    /// „dark“ oder „light“ erzwingen.
    pub theme: String,
}

fn main() -> glib::ExitCode {
    let mut launch = Launch::default();
    let args: Vec<String> = std::env::args().collect();
    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--demo" => launch.demo = true,
            "--view" => {
                i += 1;
                launch.view = args.get(i).cloned().unwrap_or_default();
            }
            "--theme" => {
                i += 1;
                launch.theme = args.get(i).cloned().unwrap_or_default();
            }
            "--version" => {
                println!("Mail42 {VERSION}");
                return glib::ExitCode::SUCCESS;
            }
            _ => {}
        }
        i += 1;
    }

    // Passwörter in den Schlüsselbund des Desktops (GNOME-Schlüsselbund), sonst Ersatzspeicher.
    if !launch.demo {
        mail42_core::use_secret_vault(Box::new(vault::DesktopVault::default()));
    }

    glib::set_application_name("Mail42");
    let app = adw::Application::builder()
        .application_id(APP_ID)
        .flags(if launch.demo { gio::ApplicationFlags::NON_UNIQUE } else { gio::ApplicationFlags::empty() })
        .build();
    let l = launch.clone();
    app.connect_activate(move |app| {
        if let Some(w) = app.active_window() {
            w.present();
            return;
        }
        app::App::start(app, l.clone());
    });
    app.run_with_args::<&str>(&[])
}
