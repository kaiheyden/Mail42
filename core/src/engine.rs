//! Die zentrale Schnittstelle, die jede Oberfläche benutzt.
//!
//! Alle Methoden sind blockierend und threadsicher. Die Oberfläche ruft sie
//! im Hintergrund auf (Windows: `Task.Run`, Mac: `Task.detached`), damit das
//! Fenster nie hängt.

use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use chrono::Local;

use crate::error::{Mail42Error, Result};
use crate::format;
use crate::model::*;
use crate::oauth::Credential;
use crate::settings::AppSettings;
use crate::store::{MessageFilter, MsgRow, Store};
use crate::theme::{build_theme, Theme};
use crate::{
    compose, demo, drafts, home, imap_sync, mime, oauth, safety, secrets, signature, update,
};

#[derive(uniffi::Object)]
pub struct MailEngine {
    pub(crate) store: Mutex<Store>,
    /// Lese-Leitung zur selben Datenbank: Liste, Mail öffnen, Seitenleiste und Startseite warten nie auf den
    /// Abgleich oder den Suchindex, die über `store` schreiben.
    pub(crate) reader: Mutex<Store>,
    sync_lock: Mutex<()>,
    data_dir: PathBuf,
    /// Eine Anmeldung im Browser, auf deren Antwort Mail42 gerade wartet.
    oauth_pending: Mutex<Option<oauth::Pending>>,
    oauth_cancel: Mutex<Option<Arc<std::sync::atomic::AtomicBool>>>,
    /// Bestätigte Absender-Domain je Mail (für Firmenlogos), damit der Kopf nur einmal gelesen wird.
    logo_domains: Mutex<std::collections::HashMap<i64, Option<String>>>,
    /// Eine Anmeldung beim Postfach-Server (MCP), auf deren Antwort Mail42 gerade wartet.
    mcp_pending: Mutex<Option<crate::mcp_auth::Pending>>,
    mcp_cancel: Mutex<Option<Arc<std::sync::atomic::AtomicBool>>>,
    /// Setzt [`Engine::stop_waiting`]: beendet das Warten auf neue Mails (IDLE).
    idle_stop: Arc<std::sync::atomic::AtomicBool>,
}

impl MailEngine {
    /// Verbindung zum Postfach-Server (MCP), `None` wenn keiner eingetragen ist. Ein fester Schlüssel geht
    /// vor; sonst die Anmeldung im Browser, deren kurzlebiger Schlüssel bei Bedarf erneuert wird.
    fn mcp_client(&self) -> Result<Option<crate::mcp::Client>> {
        let (url, token) = {
            let s = self.store();
            (
                s.setting(crate::mcp::URL_SETTING).unwrap_or_default(),
                secrets::password(&s, crate::mcp::SECRET_ID).unwrap_or_default(),
            )
        };
        if url.trim().is_empty() {
            return Ok(None);
        }
        if !token.trim().is_empty() {
            return crate::mcp::Client::connect(&url, &token).map(Some);
        }
        let Some(access) = crate::mcp_auth::access_token(&self.store, &url)? else {
            return crate::mcp::Client::connect(&url, "").map_err(|e| match e {
                Mail42Error::Authentication(e) => Mail42Error::Authentication(format!(
                    "{e} Falls er eine Anmeldung verlangt: in den Einstellungen unter „Postfach für Deep Thought“ auf „Anmelden“ tippen."
                )),
                other => other,
            }).map(Some);
        };
        match crate::mcp::Client::connect(&url, &access) {
            // Der Schlüssel kann vorzeitig ungültig werden: einmal frisch holen.
            Err(Mail42Error::Authentication(_)) => {
                crate::mcp_auth::forget();
                let access = crate::mcp_auth::access_token(&self.store, &url)?.unwrap_or_default();
                crate::mcp::Client::connect(&url, &access).map(Some)
            }
            other => other.map(Some),
        }
    }

    /// Alle IMAP-Konten gleichzeitig abgleichen, jedes über seine eigene Verbindung.
    fn sync_accounts(
        &self,
        sync: fn(&Mutex<Store>, &crate::store::AccountRow) -> Result<u32>,
    ) -> SyncReport {
        let _guard = self.sync_lock.lock().unwrap_or_else(|p| p.into_inner());
        let mut report = SyncReport {
            accounts_synced: 0,
            new_messages: 0,
            errors: vec![],
            offline: vec![],
        };
        let accounts = match self.store().accounts() {
            Ok(a) => a,
            Err(e) => {
                report.errors.push(e.to_string());
                return report;
            }
        };
        let store = &self.store;
        let results: Vec<(String, Result<u32>)> = std::thread::scope(|scope| {
            let jobs: Vec<_> = accounts
                .iter()
                .filter(|a| a.kind == AccountKind::Imap)
                .map(|a| {
                    scope.spawn(move || {
                        // Direkt nach dem Aufwachen ist das Netz oft noch nicht da: Verbindungsfehler
                        // noch zweimal kurz versuchen, bevor er zählt.
                        let mut result = sync(store, a);
                        for wait in [1500, 4000] {
                            if !matches!(result, Err(Mail42Error::Connection(_))) {
                                break;
                            }
                            std::thread::sleep(std::time::Duration::from_millis(wait));
                            result = sync(store, a);
                        }
                        (a.name.clone(), result)
                    })
                })
                .collect();
            jobs.into_iter().filter_map(|j| j.join().ok()).collect()
        });
        for (name, result) in results {
            match result {
                Ok(n) => {
                    report.accounts_synced += 1;
                    report.new_messages += n;
                }
                Err(Mail42Error::Connection(e)) => report.offline.push(format!("{name}: {e}")),
                Err(e) => report.errors.push(format!("{name}: {e}")),
            }
        }
        report
    }

    /// Senden über den Postausgang. Hat Mail42 dabei eine andere Kombination aus Port und
    /// Verschlüsselung gefunden, die funktioniert, wird sie für das Konto gespeichert.
    fn send_over_smtp(
        &self,
        account: &crate::store::AccountRow,
        credential: &oauth::Credential,
        message: &lettre::Message,
    ) -> Result<()> {
        if let Some((port, security)) = compose::send_smtp(account, credential, message)? {
            let _ = self.store().set_smtp_transport(account.id, port, security);
        }
        Ok(())
    }

    pub(crate) fn store(&self) -> std::sync::MutexGuard<'_, Store> {
        self.store.lock().unwrap_or_else(|p| p.into_inner())
    }

    /// Ein Schritt Suchindex: lesen über die Lese-Leitung, Text ohne Sperre herausziehen, dann kurz schreiben.
    /// So hält der Index die Liste nicht auf.
    pub(crate) fn fts_step(&self, limit: u32) -> Result<u32> {
        // Lesen über die schreibende Leitung (die Oberfläche nutzt die andere), aber ohne sie beim Zerlegen zu halten.
        let todo = self.store().fts_todo(limit)?;
        // In Häppchen schreiben, damit die Schreibsperre nie lange gehalten wird.
        let entries = crate::store::fts_prepare(todo);
        let mut done = 0;
        for chunk in entries.chunks(50) {
            done += self.store().fts_write(chunk)?;
        }
        Ok(done)
    }

    /// Nur lesen: eigene Verbindung, die nie auf schreibende Arbeit (Abgleich, Index) warten muss.
    pub(crate) fn reader(&self) -> std::sync::MutexGuard<'_, Store> {
        self.reader.lock().unwrap_or_else(|p| p.into_inner())
    }

    pub(crate) fn row(&self, m: &MsgRow, palette: &[String], now: chrono::DateTime<Local>) -> MessageRow {
        // Wie im Leitstand steht dort immer ein Name, nie eine nackte Adresse.
        let sender = if m.from_name.trim().is_empty()
            || m.from_name.contains('@')
            || format::is_generic_name(&m.from_name)
        {
            format::name_from_email(&m.from_email)
        } else {
            m.from_name.clone()
        };
        // In „Gesendet“ und „Entwürfe“ ist der Empfänger interessanter als man selbst.
        let (shown, shown_email) = if matches!(m.role, FolderRole::Sent | FolderRole::Drafts) {
            let to = m.to_list.split(',').next().unwrap_or("").to_string();
            (format!("An: {to}"), to)
        } else {
            (sender.clone(), m.from_email.clone())
        };
        MessageRow {
            id: m.id,
            account_id: m.account_id,
            initials: format::initials(if shown_email == m.from_email {
                &sender
            } else {
                &shown_email
            }),
            avatar_color: format::avatar_color(&shown_email),
            sender: shown,
            sender_email: shown_email,
            subject: if m.subject.is_empty() {
                "(Kein Betreff)".into()
            } else {
                m.subject.clone()
            },
            preview: crate::mime::tidy_preview(&m.preview),
            date_label: format::list_date(m.date, now),
            timestamp: m.date,
            unread: !m.seen,
            flagged: m.flagged,
            answered: m.answered,
            has_attachments: m.has_attachments,
            categories: categories(&m.keywords, palette),
            section: String::new(),
            important: false,
            bulk: false,
            thread_id: String::new(),
            // Kai 12.12.2026: In anderen Mailprogrammen angeheftete Mails tragen auf dem Server die Fahne
            // (\\Flagged). Die stehen auf allen Geräten wie Angeheftetes oben, nicht nur Mail42s eigener Pin.
            pinned: crate::team::is_pinned(&m.keywords) || m.flagged,
            work_state: crate::team::read(&m.keywords).0,
            handler: crate::team::read(&m.keywords).1,
            handled_by_me: false,
            chips: vec![],
            to_me: true,
            place: String::new(),
            filed: false,
        }
    }
}

fn categories(keywords: &str, palette: &[String]) -> Vec<Category> {
    keywords
        .split('\n')
        .filter(|k| !k.is_empty() && !crate::team::is_internal(k))
        .map(|k| Category {
            name: k.to_string(),
            color: category_color(k, palette),
        })
        .collect()
}

/// Feste Farbe pro Kategorie: bekannte Namen wie gewohnt, alle anderen stabil nach Namen.
fn category_color(name: &str, palette: &[String]) -> String {
    let idx = match name {
        "Wichtig" => 0,
        "Rechnung" => 1,
        "Kunde" => 4,
        "Intern" => 3,
        "Privat" => 5,
        _ => name
            .bytes()
            .fold(0usize, |a, b| a.wrapping_mul(31).wrapping_add(b as usize)),
    };
    palette[idx % palette.len()].clone()
}

/// So viele Adressen schlägt Mail42 beim Schreiben höchstens vor. Die Liste lässt sich rollen.
const SUGGESTIONS: usize = 20;

/// Unter dieser Nummer liegt der geheime OpenPGP-Schlüssel eines Kontos im Schlüsselbund.
fn pgp_secret_id(account_id: i64) -> i64 {
    -2_000_000_000 - account_id
}

fn pgp_key(row: &crate::store::PgpKeyRow) -> PgpKey {
    let pretty = row
        .fingerprint
        .as_bytes()
        .chunks(4)
        .map(|c| String::from_utf8_lossy(c).to_string())
        .collect::<Vec<_>>()
        .join(" ");
    PgpKey {
        fingerprint: row.fingerprint.clone(),
        fingerprint_pretty: pretty,
        user_id: row.user_id.clone(),
        emails: row.emails.clone(),
        own: row.account_id.is_some(),
        account_id: row.account_id.unwrap_or(0),
    }
}

#[uniffi::export]
impl MailEngine {
    /// Öffnet (oder erstellt) den lokalen Speicher im angegebenen Ordner.
    /// Windows: `%LOCALAPPDATA%\Mail42`, Mac: `~/Library/Application Support/Mail42`.
    #[uniffi::constructor]
    pub fn open(data_dir: String) -> Result<Arc<Self>> {
        let dir = PathBuf::from(&data_dir);
        std::fs::create_dir_all(&dir)
            .map_err(|e| Mail42Error::Storage(format!("{data_dir}: {e}")))?;
        let store = Store::open(&dir.join("mail42.sqlite"))?;
        let reader = Store::open_reader(&dir.join("mail42.sqlite"))?;
        Ok(Arc::new(MailEngine {
            store: Mutex::new(store),
            reader: Mutex::new(reader),
            sync_lock: Mutex::new(()),
            data_dir: dir,
            oauth_pending: Mutex::new(None),
            oauth_cancel: Mutex::new(None),
            logo_domains: Mutex::new(Default::default()),
            mcp_pending: Mutex::new(None),
            mcp_cancel: Mutex::new(None),
            idle_stop: Arc::new(std::sync::atomic::AtomicBool::new(false)),
        }))
    }

    pub fn data_dir(&self) -> String {
        self.data_dir.to_string_lossy().into_owned()
    }

    // ---------- Einstellungen und Aussehen ----------

    pub fn settings(&self) -> AppSettings {
        let s = self.reader();
        AppSettings::from_lookup(|k| s.setting(k))
    }

    pub fn save_settings(&self, settings: AppSettings) -> Result<()> {
        let s = self.store();
        for (k, v) in settings.to_pairs() {
            s.set_setting(k, &v)?;
        }
        Ok(())
    }

    /// Alle Design-Werte für hell (`dark = false`) oder dunkel.
    pub fn theme(&self, dark: bool) -> Theme {
        build_theme(&self.settings(), dark)
    }

    /// Texte und Farben des „42“-Startbildschirms.
    pub fn intro(&self) -> crate::theme::IntroSpec {
        crate::theme::intro()
    }

    /// Texte, Figuren und Töne des versteckten Mini-Spiels hinter der 42.
    pub fn game(&self) -> crate::game::GameSpec {
        crate::game::spec()
    }

    // ---------- Konten ----------

    pub fn accounts(&self) -> Result<Vec<Account>> {
        let s = self.store();
        let now = Local::now();
        s.accounts()?
            .into_iter()
            .map(|a| {
                Ok(Account {
                    unread: s.unread_in_inbox(a.id)?,
                    id: a.id,
                    label: account_label(&a),
                    logo: a.logo,
                    name: a.name,
                    email: a.email,
                    kind: a.kind,
                    color: a.color,
                    last_sync_label: format::relative(a.last_sync, now),
                })
            })
            .collect()
    }

    /// Welches hinterlegte Anbieterzeichen zu einem Konto passt (für alle Oberflächen gleich):
    /// "google", "microsoft", "strato", "klug" oder leer (dann Anfangsbuchstabe). Ein eigenes Logo geht immer vor.
    pub fn account_brand(&self, account_id: i64) -> Result<String> {
        let s = self.store();
        let a = s.account(account_id)?;
        Ok(brand_for(&account_label(&a), &a.email, &a.imap_host).to_string())
    }

    /// Anzeigename und Logo eines Kontos ändern. Ein leerer Name stellt den Namen des Anbieters wieder her.
    pub fn set_account_look(&self, account_id: i64, label: String, logo: String) -> Result<()> {
        let s = self.store();
        s.account(account_id)?;
        s.set_account_look(account_id, label.trim(), logo.trim())
    }

    /// Legt das Demo-Postfach mit Beispielmails an (nur einmal).
    pub fn add_demo_account(&self) -> Result<i64> {
        let s = self.store();
        if let Some(a) = s
            .accounts()?
            .into_iter()
            .find(|a| a.kind == AccountKind::Demo)
        {
            return Ok(a.id);
        }
        let id = demo::create(&s)?;
        // Dazu ein paar Termine und Kontakte, damit Kalender und Adressbuch nicht leer sind.
        crate::calendar::create_demo(&s, Local::now())?;
        crate::contacts::create_demo(&s)?;
        Ok(id)
    }

    /// Schlägt Servereinstellungen anhand der E-Mail-Adresse vor.
    pub fn suggest_settings(&self, email: String) -> ImapAccountSettings {
        suggest(&email)
    }

    /// Prüft Server und Anmeldung, ohne etwas zu speichern.
    pub fn test_imap(&self, settings: ImapAccountSettings) -> Result<()> {
        let mut session = imap_sync::connect(&imap_sync::ConnectParams {
            host: &settings.imap_host,
            port: settings.imap_port,
            security: settings.imap_security,
            username: &settings.username,
            credential: &Credential::Password(settings.password.clone()),
        })?;
        let _ = session.logout();
        Ok(())
    }

    /// Die Server-Einstellungen eines Kontos zum Bearbeiten. Das Passwort bleibt leer (es steht im Schlüsselbund).
    pub fn account_settings(&self, account_id: i64) -> Result<ImapAccountSettings> {
        let a = self.store().account(account_id)?;
        Ok(ImapAccountSettings {
            name: a.name,
            email: a.email,
            imap_host: a.imap_host,
            imap_port: a.imap_port,
            imap_security: a.imap_security,
            username: a.username,
            password: String::new(),
            smtp_host: a.smtp_host,
            smtp_port: a.smtp_port,
            smtp_security: a.smtp_security,
        })
    }

    /// Server-Einstellungen eines Kontos ändern. Mit neuem Passwort wird die Anmeldung erst geprüft;
    /// ein leeres Passwort lässt das gespeicherte, wie es ist.
    pub fn update_imap_account(
        &self,
        account_id: i64,
        settings: ImapAccountSettings,
    ) -> Result<()> {
        imap_sync::forget_connections();
        if !settings.email.contains('@') {
            return Err(Mail42Error::InvalidInput(
                "Bitte eine gültige E-Mail-Adresse eingeben".into(),
            ));
        }
        if settings.imap_host.trim().is_empty()
            || settings.imap_port == 0
            || settings.smtp_port == 0
        {
            return Err(Mail42Error::InvalidInput(
                "Bitte Server und Port für Posteingang und Postausgang eintragen".into(),
            ));
        }
        if !settings.password.is_empty() {
            self.test_imap(settings.clone())?;
        }
        let s = self.store();
        let name = if settings.name.trim().is_empty() {
            settings.email.trim()
        } else {
            settings.name.trim()
        };
        s.update_account_servers(
            account_id,
            name,
            settings.email.trim(),
            settings.imap_host.trim(),
            settings.imap_port,
            settings.imap_security,
            settings.username.trim(),
            settings.smtp_host.trim(),
            settings.smtp_port,
            settings.smtp_security,
        )?;
        if !settings.password.is_empty() {
            secrets::set_password(&s, account_id, &settings.password)?;
        }
        Ok(())
    }

    /// Prüft die Anmeldung und legt das Konto an. Das Passwort geht in den
    /// Schlüsselbund des Betriebssystems.
    pub fn add_imap_account(&self, settings: ImapAccountSettings) -> Result<i64> {
        if !settings.email.contains('@') {
            return Err(Mail42Error::InvalidInput(
                "Bitte eine gültige E-Mail-Adresse eingeben".into(),
            ));
        }
        self.test_imap(settings.clone())?;
        let s = self.store();
        let color_idx = s.accounts()?.len();
        let id = s.insert_account(
            AccountKind::Imap,
            if settings.name.trim().is_empty() {
                &settings.email
            } else {
                settings.name.trim()
            },
            settings.email.trim(),
            crate::theme::AVATAR_COLORS[color_idx % crate::theme::AVATAR_COLORS.len()],
            settings.imap_host.trim(),
            settings.imap_port,
            settings.imap_security,
            settings.username.trim(),
            settings.smtp_host.trim(),
            settings.smtp_port,
            settings.smtp_security,
        )?;
        if let Err(e) = secrets::set_password(&s, id, &settings.password) {
            let _ = s.delete_account(id);
            return Err(e);
        }
        Ok(id)
    }

    // ---------- Updates vom eigenen Server ----------

    pub fn update_setup(&self) -> UpdateSetup {
        let s = self.store();
        UpdateSetup {
            url: s.setting("update_url").unwrap_or_default(),
            channel: update::channel_name(&s.setting("update_channel").unwrap_or_default())
                .to_string(),
            available: update::built_in_key().is_some(),
        }
    }

    /// Adresse des Update-Ordners und Kanal speichern. Eine leere Adresse schaltet Updates ab.
    pub fn set_update_setup(&self, url: String, channel: String) -> Result<()> {
        let url = url.trim().trim_end_matches('/').to_string();
        let s = self.store();
        if url.is_empty() {
            s.delete_setting("update_url")?;
        } else {
            if !url.starts_with("https://") {
                return Err(Mail42Error::InvalidInput(
                    "Die Adresse des Update-Servers muss mit https:// beginnen.".into(),
                ));
            }
            s.set_setting("update_url", &url)?;
        }
        s.set_setting("update_channel", update::channel_name(&channel))
    }

    /// Fragt den eigenen Server, ob eine andere Version freigegeben ist. `current_version` ist die laufende.
    pub fn check_update(&self, current_version: String) -> Result<UpdateInfo> {
        let found = self.find_update(&current_version, update::built_in_key())?;
        Ok(match found.1 {
            update::Found::UpToDate(r) => UpdateInfo {
                install: false,
                message: format!("Mail42 ist aktuell (Version {}).", r.version),
                version: r.version,
                notes: r.notes,
            },
            update::Found::Install(r) => UpdateInfo {
                install: true,
                message: format!("Version {} ist freigegeben.", r.version),
                version: r.version,
                notes: r.notes,
            },
        })
    }

    /// Lädt die freigegebene Version, prüft sie gegen die Unterschrift und liefert den Pfad der
    /// Installationsdatei. Die App startet sie und beendet sich.
    pub fn download_update(&self, current_version: String) -> Result<String> {
        let (url, found) = self.find_update(&current_version, update::built_in_key())?;
        let update::Found::Install(release) = found else {
            return Err(Mail42Error::NotFound(
                "Es ist keine andere Version freigegeben".into(),
            ));
        };
        let dir = self.data_dir.join("updates");
        // Alte Installationsdateien wegräumen, es wird immer nur die aktuelle gebraucht.
        if let Ok(entries) = std::fs::read_dir(&dir) {
            for entry in entries.flatten() {
                if entry.file_name().to_string_lossy() != release.file {
                    let _ = std::fs::remove_file(entry.path());
                }
            }
        }
        let path = update::download(&url, &release, &dir)?;
        Ok(path.to_string_lossy().into_owned())
    }

    // ---------- Moderne Anmeldung (Microsoft 365, Google) ----------

    /// Für die Einstellungen: bei welchen Anbietern die Anmeldung im Browser eingerichtet ist.
    pub fn oauth_setups(&self) -> Vec<OAuthSetup> {
        let s = self.store();
        [OAuthProvider::Microsoft, OAuthProvider::Google]
            .into_iter()
            .map(|provider| {
                let app = oauth::stored_app(&s, provider);
                OAuthSetup {
                    provider,
                    name: oauth::provider_name(provider).to_string(),
                    client_id: app.id,
                    client_secret: app.secret,
                    needs_secret: provider == OAuthProvider::Google,
                    built_in: !oauth::built_in_app(provider).id.is_empty(),
                }
            })
            .collect()
    }

    /// Trägt die Kennung ein, unter der Mail42 beim Anbieter registriert ist. Leer schaltet die Anmeldung ab.
    pub fn set_oauth_setup(
        &self,
        provider: OAuthProvider,
        client_id: String,
        client_secret: String,
    ) -> Result<()> {
        oauth::set_client_app(
            &self.store(),
            provider,
            &oauth::ClientApp {
                id: client_id,
                secret: client_secret,
            },
        )
    }

    /// Welcher Anbieter zu einer Adresse passt, wenn dessen Anmeldung eingerichtet ist.
    pub fn oauth_provider_for(&self, email: String) -> Option<OAuthProvider> {
        let domain = email.trim().rsplit('@').next().unwrap_or("").to_lowercase();
        let provider = match domain.as_str() {
            "gmail.com" | "googlemail.com" => OAuthProvider::Google,
            "outlook.com" | "outlook.de" | "hotmail.com" | "hotmail.de" | "live.com"
            | "live.de" => OAuthProvider::Microsoft,
            _ => return None,
        };
        (!oauth::client_app(&self.store(), provider).id.is_empty()).then_some(provider)
    }

    /// Bereitet die Anmeldung vor. Liefert die Adresse, die die App im Browser öffnet.
    pub fn oauth_begin(&self, provider: OAuthProvider, email: String) -> Result<String> {
        if !email.contains('@') {
            return Err(Mail42Error::InvalidInput(
                "Bitte zuerst die E-Mail-Adresse eingeben".into(),
            ));
        }
        let app = oauth::client_app(&self.store(), provider);
        let (url, pending) = oauth::begin(provider, oauth::endpoints(provider), app, &email)?;
        // Eine ältere, nie beendete Anmeldung gilt damit als abgebrochen.
        if let Some(old) = self
            .oauth_cancel
            .lock()
            .unwrap()
            .replace(pending.cancelled.clone())
        {
            old.store(true, std::sync::atomic::Ordering::Relaxed);
        }
        *self.oauth_pending.lock().unwrap() = Some(pending);
        Ok(url)
    }

    /// Bricht eine wartende Anmeldung ab (Nutzer hat das Fenster geschlossen).
    pub fn oauth_cancel(&self) {
        if let Some(flag) = self.oauth_cancel.lock().unwrap().take() {
            flag.store(true, std::sync::atomic::Ordering::Relaxed);
        }
        self.oauth_pending.lock().unwrap().take();
    }

    /// Wartet, bis die Anmeldung im Browser fertig ist (höchstens fünf Minuten), prüft den Zugang zum
    /// Postfach und legt das Konto an. Gibt es das Konto schon, wird nur seine Anmeldung erneuert.
    pub fn oauth_finish(&self, name: String, email: String) -> Result<i64> {
        let pending =
            self.oauth_pending.lock().unwrap().take().ok_or_else(|| {
                Mail42Error::InvalidInput("Es läuft gerade keine Anmeldung".into())
            })?;
        let provider = pending.provider;
        let tokens = oauth::finish(pending, std::time::Duration::from_secs(300))?;
        self.oauth_cancel.lock().unwrap().take();
        let endpoints = oauth::endpoints(provider);
        let email = email.trim().to_string();
        let credential = Credential::Bearer(tokens.access.clone());
        let mut session = imap_sync::connect(&imap_sync::ConnectParams {
            host: endpoints.imap.0,
            port: endpoints.imap.1,
            security: endpoints.imap.2,
            username: &email,
            credential: &credential,
        })
        .map_err(|e| match e {
            Mail42Error::Authentication(text) => Mail42Error::Authentication(format!(
                "{text} Hast du dich im Browser mit {email} angemeldet?"
            )),
            other => other,
        })?;
        let _ = session.logout();
        self.store_oauth_account(provider, &name, &email, &tokens)
    }
}

impl MailEngine {
    /// Holt und prüft die aktuelle Freigabe und merkt sich ihre laufende Nummer.
    fn find_update(
        &self,
        current_version: &str,
        key: Option<&str>,
    ) -> Result<(String, update::Found)> {
        let key = key.ok_or_else(|| {
            Mail42Error::InvalidInput(
                "Diese Version von Mail42 wurde ohne Update-Schlüssel gebaut und kann keine Updates einspielen.".into(),
            )
        })?;
        let (url, channel, last) = {
            let s = self.store();
            (
                s.setting("update_url").unwrap_or_default(),
                s.setting("update_channel").unwrap_or_default(),
                s.setting("update_serial")
                    .and_then(|v| v.parse::<u64>().ok())
                    .unwrap_or(0),
            )
        };
        if url.is_empty() {
            return Err(Mail42Error::InvalidInput(
                "Es ist noch kein Update-Server eingetragen.".into(),
            ));
        }
        let found = update::check(&url, &channel, current_version, key, last)?;
        let serial = match &found {
            update::Found::UpToDate(r) | update::Found::Install(r) => r.serial,
        };
        if serial > last {
            self.store()
                .set_setting("update_serial", &serial.to_string())?;
        }
        Ok((url, found))
    }

    /// Legt das Konto an oder erneuert die Anmeldung eines vorhandenen Kontos mit derselben Adresse.
    fn store_oauth_account(
        &self,
        provider: OAuthProvider,
        name: &str,
        email: &str,
        tokens: &oauth::Tokens,
    ) -> Result<i64> {
        let refresh = tokens
            .refresh
            .as_deref()
            .ok_or_else(|| Mail42Error::Authentication("Der dauerhafte Schlüssel fehlt".into()))?;
        let endpoints = oauth::endpoints(provider);
        let secret = oauth::pack_secret(provider, refresh);
        let s = self.store();
        let existing = s
            .accounts()?
            .into_iter()
            .find(|a| a.kind == AccountKind::Imap && a.email.eq_ignore_ascii_case(email));
        let id = match existing {
            Some(account) => {
                secrets::set_password(&s, account.id, &secret)?;
                account.id
            }
            None => {
                let color_idx = s.accounts()?.len();
                let id = s.insert_account(
                    AccountKind::Imap,
                    if name.trim().is_empty() {
                        email
                    } else {
                        name.trim()
                    },
                    email,
                    crate::theme::AVATAR_COLORS[color_idx % crate::theme::AVATAR_COLORS.len()],
                    endpoints.imap.0,
                    endpoints.imap.1,
                    endpoints.imap.2,
                    email,
                    endpoints.smtp.0,
                    endpoints.smtp.1,
                    endpoints.smtp.2,
                )?;
                if let Err(e) = secrets::set_password(&s, id, &secret) {
                    let _ = s.delete_account(id);
                    return Err(e);
                }
                id
            }
        };
        oauth::remember(&s.scope(), id, tokens);
        Ok(id)
    }
}

#[uniffi::export]
impl MailEngine {
    pub fn remove_account(&self, account_id: i64) -> Result<()> {
        imap_sync::forget_connections();
        let s = self.store();
        // Kalender und Kontakte, die über die Anmeldung dieses Kontos kamen, gehen mit.
        if let Some(connection) = crate::dav::of_account(&s, account_id)? {
            crate::dav::remove(&s, connection)?;
        }
        oauth::forget(&s.scope(), account_id);
        secrets::delete_password(&s, account_id);
        secrets::delete_password(&s, pgp_secret_id(account_id));
        for key in s.pgp_keys()? {
            if key.account_id == Some(account_id) {
                s.delete_pgp_key(&key.fingerprint)?;
            }
        }
        s.delete_account(account_id)
    }

    // ---------- Abgleich ----------

    /// Gleicht alle Konten ab. Fehler einzelner Konten stehen im Bericht,
    /// die anderen Konten werden trotzdem abgeglichen.
    pub fn sync_all(&self) -> SyncReport {
        let mut report = self.sync_accounts(imap_sync::sync_account);
        // Regeln für neue Mails (Kai 13.12.2026).
        self.apply_rules_to_new();
        // Alte Vorschauen mit Newsletter-Resten nach und nach neu bilden.
        let _ = self.store().refresh_previews(400);
        // Kalender und Adressbücher von Servern gleich mit abgleichen.
        let (_, errors) = crate::dav::sync_all(&self.store);
        for e in errors {
            let l = e.to_lowercase();
            if l.contains("verbindung") || l.contains("erreichbar") || l.contains("timed out") {
                report.offline.push(e);
            } else {
                report.errors.push(e);
            }
        }
        report
    }

    /// Push statt Abholen: wartet höchstens `max_seconds`, bis bei einem Konto eine neue Mail ankommt (IMAP
    /// IDLE, alle Konten gleichzeitig). `true` heißt: jetzt [`Self::sync_inbox`] aufrufen. Konten ohne IDLE
    /// oder ohne Netz melden sich nach höchstens zwei Minuten mit `true`, damit die App dort selbst nachsieht.
    pub fn wait_for_mail(self: Arc<Self>, max_seconds: u32) -> bool {
        self.wait_for_mail_every(max_seconds, 10)
    }

    /// Wie [`MailEngine::wait_for_mail`], aber die IDLE-Verbindung meldet sich nur alle `slice_seconds`
    /// beim Server (5 bis 600). Für eine dauerhafte Verbindung im Hintergrund: Eine neue Mail kommt
    /// trotzdem sofort an, das Handy funkt aber seltener (Akku).
    ///
    /// Meldet ein Konto etwas, kommt die Antwort sofort, ohne auf die anderen Konten zu warten (deren
    /// Verbindungen enden von selbst nach ihrem Abschnitt). Früher wartete es auf alle: mit zwei Konten kam
    /// eine neue Mail erst nach bis zu einem Abschnitt an (Kai, 11.12.2026). [`MailEngine::stop_waiting`]
    /// wirkt ebenso sofort.
    pub fn wait_for_mail_every(self: Arc<Self>, max_seconds: u32, slice_seconds: u32) -> bool {
        use std::sync::atomic::{AtomicBool, Ordering};
        use std::time::{Duration, Instant};
        let slice = Duration::from_secs(slice_seconds.clamp(5, 600) as u64);
        self.idle_stop.store(false, Ordering::Relaxed);
        let accounts: Vec<_> = match self.store().accounts() {
            Ok(a) => a
                .into_iter()
                .filter(|a| a.kind == AccountKind::Imap)
                .collect(),
            Err(_) => return false,
        };
        if accounts.is_empty() {
            return false;
        }
        let max = Duration::from_secs(max_seconds.clamp(30, 29 * 60) as u64);
        // Beendet die Warter dieser Runde (bei IDLE nach ihrem laufenden Abschnitt).
        let done = Arc::new(AtomicBool::new(false));
        let (tx, rx) = std::sync::mpsc::channel::<bool>();
        let count = accounts.len();
        for a in accounts {
            let me = self.clone();
            let tx = tx.clone();
            let done = done.clone();
            std::thread::spawn(move || {
                let hit = match imap_sync::wait_for_inbox(&me.store, &a, max, slice, &done) {
                    Ok(changed) => changed,
                    // Kein IDLE oder kein Netz: nach einer Minute soll die App selbst nachsehen.
                    Err(_) => {
                        let until = Instant::now() + max.min(Duration::from_secs(60));
                        while Instant::now() < until && !done.load(Ordering::Relaxed) {
                            std::thread::sleep(Duration::from_millis(500));
                        }
                        !done.load(Ordering::Relaxed)
                    }
                };
                let _ = tx.send(hit);
            });
        }
        drop(tx);
        let deadline = Instant::now() + max + slice + Duration::from_secs(5);
        let mut finished = 0;
        let result = loop {
            if self.idle_stop.load(Ordering::Relaxed) {
                break false;
            }
            match rx.recv_timeout(Duration::from_millis(250)) {
                Ok(true) => break !self.idle_stop.load(Ordering::Relaxed),
                Ok(false) => {
                    finished += 1;
                    if finished == count {
                        break false;
                    }
                }
                Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {
                    if Instant::now() > deadline {
                        break false;
                    }
                }
                Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => break false,
            }
        };
        done.store(true, Ordering::Relaxed);
        result
    }

    /// Neue Mails, die eine Benachrichtigung wert sind (Kai: nur Wichtiges): ungelesen im Posteingang,
    /// seit der letzten Meldung angekommen, keine Newsletter, keine Absender wie „noreply“. Merkt sich, bis
    /// wohin gemeldet wurde; beim allerersten Aufruf meldet es nichts (sonst käme der ganze Altbestand).
    pub fn mails_to_notify(&self) -> Vec<MessageRow> {
        const KEY: &str = "notified_upto";
        let s = self.store();
        let Ok(rows) = s.list(&crate::store::MessageFilter::Unread, None, 200) else {
            return vec![];
        };
        let newest = rows.iter().map(|m| m.id).max().unwrap_or(0);
        let Some(upto) = s.setting(KEY).and_then(|v| v.parse::<i64>().ok()) else {
            let _ = s.set_setting(KEY, &newest.to_string());
            return vec![];
        };
        if newest > upto {
            let _ = s.set_setting(KEY, &newest.to_string());
        }
        let own: std::collections::HashSet<String> = s.own_addresses().unwrap_or_default();
        let palette = crate::theme::category_palette();
        let now = Local::now();
        rows.iter()
            .filter(|m| m.id > upto && !m.is_newsletter && !own.contains(&m.from_email))
            .filter(|m| {
                let local = m.from_email.split('@').next().unwrap_or("").to_lowercase();
                ![
                    "noreply",
                    "no-reply",
                    "no_reply",
                    "donotreply",
                    "do-not-reply",
                    "mailer-daemon",
                    "notification",
                    "notifications",
                    "newsletter",
                    "news",
                    "marketing",
                ]
                .iter()
                .any(|w| {
                    local == *w
                        || local.starts_with(&format!("{w}."))
                        || local.starts_with(&format!("{w}-"))
                })
            })
            .take(10)
            .map(|m| self.row(m, &palette, now))
            .collect()
    }

    /// Deep Thought als Morgenbriefing: was heute ansteht, in wenigen ruhigen Sätzen (ohne KI, ohne Kosten).
    /// Leer, wenn es nichts zu sagen gibt (keine Termine, nichts Offenes).
    pub fn morning_briefing(&self) -> String {
        let events: Vec<CalendarEvent> = self
            .calendar_agenda(1)
            .unwrap_or_default()
            .into_iter()
            .filter(|d| d.title == "Heute")
            .flat_map(|d| d.events)
            .collect();
        let (reply, news) = {
            let s = self.store();
            (
                crate::home::needs_reply(&s).unwrap_or_default(),
                crate::home::news(&s).unwrap_or_default(),
            )
        };
        let name = |m: &MsgRow| {
            if m.from_name.trim().is_empty()
                || m.from_name.contains('@')
                || format::is_generic_name(&m.from_name)
            {
                format::name_from_email(&m.from_email)
            } else {
                m.from_name.clone()
            }
        };
        let mut parts: Vec<String> = vec![];
        match events.len() {
            0 => {}
            1 => parts.push(format!(
                "Heute steht ein Termin an: {} {}.",
                events[0].title,
                if events[0].all_day {
                    "ganztägig".to_string()
                } else {
                    format!(
                        "um {}",
                        events[0]
                            .time_label
                            .split(['–', '-'])
                            .next()
                            .unwrap_or("")
                            .trim()
                    )
                }
            )),
            n => parts.push(format!(
                "Heute stehen {n} Termine an, der erste: {} {}.",
                events[0].title,
                if events[0].all_day {
                    "ganztägig".to_string()
                } else {
                    format!(
                        "um {}",
                        events[0]
                            .time_label
                            .split(['–', '-'])
                            .next()
                            .unwrap_or("")
                            .trim()
                    )
                }
            )),
        }
        match reply.len() {
            0 => {}
            1 => parts.push(format!(
                "Eine Mail wartet auf deine Antwort, von {}.",
                name(&reply[0])
            )),
            n => parts.push(format!(
                "{n} Mails warten auf deine Antwort, zum Beispiel von {}.",
                name(&reply[0])
            )),
        }
        let fresh = news.iter().filter(|m| !m.seen).count();
        if fresh > 0 {
            parts.push(if fresh == 1 {
                format!(
                    "Neu ist eine Mail von {}: „{}“.",
                    name(&news[0]),
                    news[0].subject
                )
            } else {
                format!(
                    "Neu und wichtig sind {fresh} Mails, die neueste von {}.",
                    name(&news[0])
                )
            });
        }
        if parts.is_empty() {
            return String::new();
        }
        format!("Guten Morgen. {} Keine Panik.", parts.join(" "))
    }

    /// Für das Widget auf dem Handy-Startbildschirm: ungelesene Mails im Posteingang und die nächsten Termine.
    pub fn widget_summary(&self) -> WidgetSummary {
        let now = Local::now();
        let (unread, mails) = {
            let s = self.store();
            let mut rows = s
                .list(&MessageFilter::AllInboxes, None, 1000)
                .unwrap_or_default();
            rows.retain(|m| !m.seen);
            let mails = rows
                .iter()
                .take(4)
                .map(|m| HomeCard {
                    message_id: m.id,
                    account_id: m.account_id,
                    sender: if m.from_name.trim().is_empty()
                        || m.from_name.contains('@')
                        || format::is_generic_name(&m.from_name)
                    {
                        format::name_from_email(&m.from_email)
                    } else {
                        m.from_name.clone()
                    },
                    time: format::list_date(m.date, now),
                    title: if m.subject.is_empty() {
                        "(Kein Betreff)".into()
                    } else {
                        m.subject.clone()
                    },
                    line: crate::mime::tidy_preview(&m.preview)
                        .chars()
                        .take(120)
                        .collect(),
                })
                .collect();
            (rows.len() as u32, mails)
        };
        let ts = now.timestamp();
        let events = self
            .calendar_agenda(7)
            .unwrap_or_default()
            .into_iter()
            .flat_map(|d| d.events.into_iter().map(move |e| (d.title.clone(), e)))
            .filter(|(_, e)| e.end > ts)
            .take(5)
            .map(|(day, e)| WidgetEvent {
                color: e.color.clone(),
                location: e.location.clone(),
                end: if e.all_day { String::new() } else { e.time_label.split(['–', '-']).nth(1).unwrap_or("").trim().to_string() },
                day,
                time: if e.all_day {
                    "ganztägig".into()
                } else {
                    e.time_label
                        .split(['–', '-'])
                        .next()
                        .unwrap_or("")
                        .trim()
                        .to_string()
                },
                title: e.title,
            })
            .collect();
        use chrono::Datelike as _;
        let today = format!(
            "{}, {}. {}",
            ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"]
                [now.weekday().num_days_from_monday() as usize],
            now.day(),
            ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
                [now.month0() as usize]
        );
        WidgetSummary {
            unread,
            mails,
            events,
            today,
        }
    }

    /// Beendet [`Self::wait_for_mail`] (etwa wenn die App in den Hintergrund geht).
    pub fn stop_waiting(&self) {
        self.idle_stop
            .store(true, std::sync::atomic::Ordering::Relaxed);
        // Die Apps rufen das auch bei einem Netzwechsel: offen gehaltene Verbindungen gelten dann nicht mehr.
        imap_sync::forget_connections();
    }

    /// Der schnelle Abgleich beim Öffnen: nur die Posteingänge aller Konten, gleichzeitig. Die App
    /// zeigt das Ergebnis sofort und ruft danach leise [`Self::sync_all`] für den Rest auf.
    pub fn sync_inbox(&self) -> SyncReport {
        let report = self.sync_accounts(imap_sync::sync_inbox);
        self.apply_rules_to_new();
        report
    }

    // ---------- Seitenleiste und Listen ----------

    pub fn sidebar(&self) -> Result<Vec<SidebarSection>> {
        self.wake_snoozed();
        let s = self.reader();
        let accounts = s.accounts()?;
        let all_unread = s.count(&MessageFilter::Unread)?;
        let flagged = s.count(&MessageFilter::Flagged)?;
        let awaiting = home::awaiting(&s)?.len() as u32;
        let item = |key: String, title: &str, icon, unread, depth| SidebarItem {
            key,
            title: title.into(),
            icon,
            unread,
            depth,
            parent_key: String::new(),
            color: String::new(),
        };
        let mut sections = vec![SidebarSection {
            title: String::new(),
            account_id: 0,
            logo: String::new(),
            color: String::new(),
            items: vec![
                item("home".into(), "Start", SidebarIcon::Home, 0, 0),
                item(
                    "all-inboxes".into(),
                    "Eingang",
                    SidebarIcon::Inbox,
                    all_unread,
                    0,
                ),
                item(
                    "flagged".into(),
                    "Markiert",
                    SidebarIcon::Flagged,
                    flagged,
                    0,
                ),
                item(
                    "smart:waiting".into(),
                    "Warten auf Antwort",
                    SidebarIcon::Waiting,
                    awaiting,
                    0,
                ),
                item(
                    "attachments".into(),
                    "Anhänge",
                    SidebarIcon::Attachment,
                    0,
                    0,
                ),
                item("calendar".into(), "Kalender", SidebarIcon::Calendar, 0, 0),
                item("contacts".into(), "Kontakte", SidebarIcon::Contacts, 0, 0),
            ],
        }];
        // „Zurückgestellt“ erscheint nur, solange dort etwas liegt.
        let snoozed = s.snoozes()?.len() as u32;
        if snoozed > 0 {
            sections[0].items.push(item(
                "smart:snoozed".into(),
                "Zurückgestellt",
                SidebarIcon::Scheduled,
                snoozed,
                0,
            ));
        }
        // „Geplant“ erscheint nur, solange Mails auf ihren Sendezeitpunkt warten.
        let waiting: Vec<_> = crate::outbox::all(&s).into_iter().filter(|w| !w.undo).collect();
        let planned = waiting.len() as u32;
        if planned > 0 {
            sections[0].items.push(item(
                "outbox".into(),
                // Ist etwas beim Senden gescheitert, heißt es deutlich „Postausgang“.
                if waiting.iter().any(|w| !w.error.is_empty()) { "Postausgang" } else { "Geplant" },
                SidebarIcon::Scheduled,
                planned,
                0,
            ));
        }
        for a in accounts {
            let folders = s.folders(a.id)?;
            let inbox_key = folders
                .iter()
                .find(|f| f.role == FolderRole::Inbox)
                .map(|f| format!("folder:{}", f.id))
                .unwrap_or_default();
            let items = folders
                .iter()
                .map(|f| {
                    let icon = match f.role {
                        FolderRole::Inbox => SidebarIcon::Inbox,
                        FolderRole::Sent => SidebarIcon::Sent,
                        FolderRole::Drafts => SidebarIcon::Drafts,
                        FolderRole::Archive => SidebarIcon::Archive,
                        FolderRole::Trash => SidebarIcon::Trash,
                        FolderRole::Junk => SidebarIcon::Junk,
                        FolderRole::Other => SidebarIcon::Folder,
                    };
                    let unread = if matches!(
                        f.role,
                        FolderRole::Inbox | FolderRole::Other | FolderRole::Archive
                    ) {
                        f.unread
                    } else {
                        0
                    };
                    let mut it = item(format!("folder:{}", f.id), &f.name, icon, unread, f.depth);
                    if f.role == FolderRole::Other {
                        // Elternordner auf dem Server, sonst der Posteingang.
                        it.parent_key = f
                            .path
                            .rsplit_once(f.delim.as_str())
                            .and_then(|(parent, _)| folders.iter().find(|p| p.path == parent))
                            .map(|p| format!("folder:{}", p.id))
                            .unwrap_or_else(|| inbox_key.clone());
                    }
                    it
                })
                .collect();
            sections.push(SidebarSection {
                title: account_label(&a),
                account_id: a.id,
                logo: a.logo.clone(),
                color: a.color,
                items,
            });
        }
        let categories = s.categories()?;
        if !categories.is_empty() {
            let palette = crate::theme::category_palette();
            sections.push(SidebarSection {
                account_id: 0,
                logo: String::new(),
                title: "Kategorien".into(),
                color: String::new(),
                items: categories
                    .into_iter()
                    .map(|(name, unread)| {
                        let mut it = item(
                            format!("category:{name}"),
                            &name,
                            SidebarIcon::Category,
                            unread,
                            0,
                        );
                        it.color = category_color(&name, &palette);
                        it
                    })
                    .collect(),
            });
        }
        Ok(sections)
    }

    // ---------- Favoriten in der Ordnerleiste ----------

    /// Orte, die über alle Konten gehen und sich als Favorit in die Leiste holen lassen
    /// (Kai, 07.12.2026). „Alle Eingänge“ steht immer fest oben und gehört nicht dazu.
    pub fn sidebar_places(&self) -> Result<Vec<SidebarItem>> {
        let s = self.reader();
        let flagged = s.count(&MessageFilter::Flagged)?;
        let awaiting = home::awaiting(&s)?.len() as u32;
        let place = |key: &str, title: &str, icon, unread| SidebarItem {
            key: key.into(),
            title: title.into(),
            icon,
            unread,
            depth: 0,
            parent_key: String::new(),
            color: String::new(),
        };
        Ok(vec![
            place("all-sent", "Gesendet", SidebarIcon::Sent, 0),
            place("all-drafts", "Entwürfe", SidebarIcon::Drafts, 0),
            place("flagged", "Markiert", SidebarIcon::Flagged, flagged),
            place("smart:waiting", "Wartet auf Antwort", SidebarIcon::Waiting, awaiting),
        ])
    }

    /// Schlüssel der Favoriten in ihrer Reihenfolge (UiState `sidebar_favorites`).
    /// Noch nie eingestellt: Gesendet und Entwürfe. „-“ heißt: bewusst keine.
    pub fn sidebar_favorite_keys(&self) -> Vec<String> {
        let raw = self.ui_state("sidebar_favorites".into());
        if raw.is_empty() {
            return vec!["all-sent".into(), "all-drafts".into()];
        }
        raw.split(',')
            .map(str::trim)
            .filter(|k| !k.is_empty() && *k != "-")
            .map(String::from)
            .collect()
    }

    /// Favorit setzen oder lösen. Neue Favoriten kommen ans Ende.
    pub fn set_sidebar_favorite(&self, key: String, favorite: bool) -> Result<()> {
        let key = key.trim().to_string();
        if key.is_empty() || key.contains(',') || key == "all-inboxes" {
            return Err(Mail42Error::InvalidInput(format!("Kein Favorit: {key}")));
        }
        let mut keys = self.sidebar_favorite_keys();
        keys.retain(|k| *k != key);
        if favorite {
            keys.push(key);
        }
        let value = if keys.is_empty() { "-".to_string() } else { keys.join(",") };
        self.set_ui_state("sidebar_favorites".into(), value)
    }

    /// Die Favoriten fertig für die Leiste: Titel, Zeichen, ungelesene Zahl. Ordner, die es nicht mehr
    /// gibt, fallen still weg. Heißen zwei Ordner gleich (z. B. „Rechnungen“ in zwei Konten),
    /// steht das Konto dahinter.
    pub fn sidebar_favorites(&self) -> Result<Vec<SidebarItem>> {
        let keys = self.sidebar_favorite_keys();
        let places = self.sidebar_places()?;
        let sidebar = self.sidebar()?;
        let mut out: Vec<(SidebarItem, String)> = Vec::new();
        for key in &keys {
            if let Some(p) = places.iter().find(|p| p.key == *key) {
                out.push((p.clone(), String::new()));
                continue;
            }
            for section in &sidebar {
                if let Some(it) = section.items.iter().find(|i| i.key == *key) {
                    let mut it = it.clone();
                    it.depth = 0;
                    it.parent_key = String::new();
                    out.push((it, section.title.clone()));
                    break;
                }
            }
        }
        let titles: Vec<String> = out.iter().map(|(i, _)| i.title.to_lowercase()).collect();
        Ok(out
            .into_iter()
            .map(|(mut it, account)| {
                let twice = titles.iter().filter(|t| **t == it.title.to_lowercase()).count() > 1;
                if twice && !account.is_empty() {
                    it.title = format!("{} · {}", it.title, account);
                }
                it
            })
            .collect())
    }

    /// Titel für die Kopfzeile über der Liste.
    pub fn mailbox_title(&self, mailbox_key: String) -> String {
        match mailbox_key.as_str() {
            "home" => "Start".into(),
            "all-inboxes" => "Eingang".into(),
            "unread" => "Ungelesen".into(),
            "flagged" => "Markiert".into(),
            "all-sent" => "Gesendet".into(),
            "all-drafts" => "Entwürfe".into(),
            "everything" => "Suche".into(),
            "smart:important" => "Wichtig heute".into(),
            "smart:reply" => "Braucht deine Antwort".into(),
            "smart:waiting" => "Warten auf Antwort".into(),
            "smart:invites" => "Termine und Einladungen".into(),
            "smart:invoices" => "Rechnungen und Belege".into(),
            "smart:newsletters" => "Newsletter".into(),
            "smart:snoozed" => "Zurückgestellt".into(),
            "outbox" => "Postausgang".into(),
            k => {
                if let Some(name) = k.strip_prefix("category:") {
                    return name.to_string();
                }
                if let Some(id) = k
                    .strip_prefix("folder:")
                    .and_then(|v| v.parse::<i64>().ok())
                {
                    if let Ok(f) = self.store().folder(id) {
                        return f.name;
                    }
                }
                if let Some(id) = k
                    .strip_prefix("account:")
                    .and_then(|v| v.parse::<i64>().ok())
                {
                    if let Ok(a) = self.store().account(id) {
                        return account_label(&a);
                    }
                }
                "Postfach".into()
            }
        }
    }

    /// Nachrichten eines Postfachs, neueste zuerst. `search` filtert nach
    /// Betreff, Absender und Vorschau.
    pub fn messages(&self, mailbox_key: String, search: Option<String>) -> Result<Vec<MessageRow>> {
        // So viele Mails zeigt eine Liste höchstens; passt zu dem, was der Abgleich je Ordner lokal hält.
        self.messages_upto(mailbox_key, search, 5000)
    }

    /// Wie [`MailEngine::messages`], aber nur die neuesten `limit` Mails (Tempo, Kai 14.12.2026): Die App
    /// zeigt damit sofort den oberen Teil der Liste und holt gleich danach mit `messages` den Rest.
    pub fn messages_first(&self, mailbox_key: String, search: Option<String>, limit: u32) -> Result<Vec<MessageRow>> {
        self.messages_upto(mailbox_key, search, limit.clamp(1, 5000))
    }

    /// Zahlen für die Reiter einer Liste, die die App nur zum Teil geladen hat (Tempo, Kai 17.12.2026: lange
    /// Ordner werden beim Scrollen nachgeladen). Zählt wie [`MailEngine::messages`] höchstens 5000 Mails.
    /// `bulk` sind Newsletter und Werbung, die nicht angeheftet sind („Sonstige“); nur im Fokus-Posteingang.
    pub fn list_counts(&self, mailbox_key: String, search: Option<String>) -> Result<ListCounts> {
        let focus = self.ui_state("focus".into()) != "0";
        let Some(f) = Self::key_filter(&mailbox_key)? else {
            let rows = self.messages_upto(mailbox_key, search, 5000)?;
            return Ok(ListCounts {
                total: rows.len() as u32,
                bulk: rows.iter().filter(|r| r.bulk && !r.pinned).count() as u32,
                pinned: rows.iter().filter(|r| r.pinned).count() as u32,
            });
        };
        let flags = self.reader().list_flags(&f, search.as_deref(), 5000)?;
        // Wie in `messages_upto`: Fokus/Sonstige nur in Posteingängen und ohne Suche.
        let inbox_like = mailbox_key == "all-inboxes"
            || mailbox_key.starts_with("account:")
            || flags.first().is_some_and(|(_, _, inbox)| mailbox_key.starts_with("folder:") && *inbox);
        let sections = focus && inbox_like && search.is_none();
        Ok(ListCounts {
            total: flags.len() as u32,
            bulk: if sections { flags.iter().filter(|(n, p, _)| *n && !*p).count() as u32 } else { 0 },
            pinned: flags.iter().filter(|(_, p, _)| *p).count() as u32,
        })
    }
}

impl MailEngine {
    /// Der Datenbank-Filter zu einem Postfach-Schlüssel. `None` für Listen, die der Kern anders bildet
    /// (Wichtig, Antworten, Wartet, Einladungen, Rechnungen, Postausgang).
    fn key_filter(key: &str) -> Result<Option<MessageFilter>> {
        Ok(Some(match key {
            "smart:snoozed" => MessageFilter::Snoozed,
            "all-inboxes" => MessageFilter::AllInboxes,
            "all-sent" => MessageFilter::Sent,
            "all-drafts" => MessageFilter::Drafts,
            "unread" => MessageFilter::Unread,
            "flagged" => MessageFilter::Flagged,
            "everything" => MessageFilter::Everything,
            "everything-trash" => MessageFilter::EverythingWithTrash,
            "smart:newsletters" => MessageFilter::Newsletters,
            "smart:important" | "smart:reply" | "smart:waiting" | "smart:invites" | "smart:invoices"
            | "outbox" => return Ok(None),
            k => {
                if let Some(id) = k.strip_prefix("folder:").and_then(|v| v.parse().ok()) {
                    MessageFilter::Folder(id)
                } else if let Some(id) = k.strip_prefix("account:").and_then(|v| v.parse().ok()) {
                    MessageFilter::AccountInbox(id)
                } else if let Some(name) = k.strip_prefix("category:") {
                    MessageFilter::Category(name.to_string())
                } else {
                    return Err(Mail42Error::InvalidInput(format!("Unbekanntes Postfach {k}")));
                }
            }
        }))
    }

    fn messages_upto(&self, mailbox_key: String, search: Option<String>, list_limit: u32) -> Result<Vec<MessageRow>> {
        #[allow(non_snake_case)]
        let LIST_LIMIT = list_limit;
        let ai_sorting = self.settings().ai_enabled; // vor dem Sperren der Datenbank lesen
        self.wake_snoozed();
        // Fokus-Posteingang: an, solange niemand ihn abschaltet.
        let focus = self.ui_state("focus".into()) != "0";
        let s = self.reader();
        let search = search.as_deref();
        let rows = match Self::key_filter(&mailbox_key)? {
            Some(f) => s.list(&f, search, LIST_LIMIT)?,
            None => match mailbox_key.as_str() {
                "smart:important" => ids_filtered(&s, home::important(&s)?, search)?,
                "smart:reply" => ids_filtered(&s, home::needs_reply(&s)?, search)?,
                "smart:waiting" => ids_filtered(&s, home::awaiting(&s)?, search)?,
                "smart:invites" => ids_filtered(&s, home::invites(&s)?, search)?,
                "smart:invoices" => ids_filtered(&s, home::invoices(&s)?, search)?,
                // Der Postausgang hat keine Mails aus der Datenbank; die Apps zeigen dafür `outbox()`.
                _ => vec![],
            },
        };
        let palette = crate::theme::category_palette();
        let now = Local::now();
        // „Braucht dich“: Mails, auf die jemand eine Antwort erwartet, und alles Wichtige.
        let mut needs_you: std::collections::HashSet<i64> =
            home::needs_reply(&s)?.iter().map(|m| m.id).collect();
        needs_you.extend(home::important(&s)?.iter().map(|m| m.id));
        let threads = crate::threads::assign(&rows);
        let chips = crate::chips::load(&s);
        let my = crate::recipients::all_mine(&s);
        let mut out: Vec<MessageRow> = rows
            .iter()
            .zip(threads)
            .map(|(m, thread)| {
                let mut row = self.row(m, &palette, now);
                row.important = m.flagged || needs_you.contains(&m.id);
                row.thread_id = thread;
                row.to_me = crate::recipients::to_me(&my, m.account_id, &m.to_list);
                row.chips = crate::chips::chips_for(
                    &chips,
                    &crate::chips::Facts {
                        email: &m.from_email,
                        subject: &m.subject,
                        unread: row.unread,
                        important: row.important,
                        newsletter: m.is_newsletter,
                    },
                );
                row
            })
            .collect();
        // Suche „Überall“: bei jedem Treffer steht klein, wo er liegt (Ordner, bei mehreren Konten auch das Konto).
        if mailbox_key.starts_with("everything") {
            let places = place_labels(&s);
            let folder_of: std::collections::HashMap<i64, i64> =
                rows.iter().map(|m| (m.id, m.folder_id)).collect();
            for row in &mut out {
                if let Some(p) = folder_of.get(&row.id).and_then(|f| places.get(f)) {
                    row.place = p.clone();
                }
            }
        }
        // Mit KI-Sortierung steht im Eingang oben, was dich braucht. Sonst nach Datum. Kai 12.12.2026: Der
        // Fokus-Posteingang (Fokus/Sonstige, „Wichtig“ oben) geht vor; mit eingeschalteter KI verschwanden
        // auf Android sonst die Reiter. „Braucht dich“ zählt dort ohnehin zu „Wichtig“.
        let inbox_like = mailbox_key == "all-inboxes"
            || mailbox_key.starts_with("account:")
            || rows
                .first()
                .is_some_and(|m| mailbox_key.starts_with("folder:") && m.role == FolderRole::Inbox);
        if ai_sorting && !focus && inbox_like && search.is_none() {
            for row in &mut out {
                row.section = if needs_you.contains(&row.id) {
                    "Braucht dich".into()
                } else {
                    "Alles andere".into()
                };
            }
            out.sort_by_key(|r| r.section != "Braucht dich"); // stabil: Datum bleibt
        } else if focus && inbox_like && search.is_none() {
            // Fokus: Wichtiges steht oben, Newsletter und Werbung liegen in einem eigenen Bereich.
            let bulk: std::collections::HashSet<i64> = rows
                .iter()
                .filter(|m| m.is_newsletter)
                .map(|m| m.id)
                .collect();
            for row in &mut out {
                row.bulk = bulk.contains(&row.id);
                row.section = if row.bulk {
                    "Newsletter und Werbung".into()
                } else if row.important {
                    "Wichtig".into()
                } else {
                    format::date_group(row.timestamp, now)
                };
            }
            // stabil: Innerhalb der Bereiche bleibt die Reihenfolge nach Datum.
            out.sort_by_key(|r| match (r.bulk, r.section == "Wichtig") {
                (true, _) => 2,
                (false, true) => 0,
                _ => 1,
            });
        } else if mailbox_key == "smart:snoozed" {
            // Was zuerst wiederkommt, steht oben; die Überschrift sagt, wann.
            let until: std::collections::HashMap<i64, i64> = s.snoozes()?.into_iter().collect();
            let at = |id: i64| until.get(&id).copied().unwrap_or(0);
            out.sort_by_key(|r| at(r.id));
            for row in &mut out {
                row.section = crate::outbox::due_label(at(row.id), now.timestamp());
            }
        } else {
            for row in &mut out {
                row.section = format::date_group(row.timestamp, now);
            }
        }
        // Angeheftete Mails stehen oben (ohne Suche, nicht bei „Später“), darunter alles wie gehabt.
        if search.is_none() && mailbox_key != "smart:snoozed" && out.iter().any(|r| r.pinned) {
            out.sort_by_key(|r| !r.pinned); // stabil
            for row in out.iter_mut().filter(|r| r.pinned) {
                row.section = "Angeheftet".into();
            }
        }
        // Abgelegte Anhänge: kleine Wolke mit Haken (Kai 13.12.2026).
        crate::filing::mark_filed(&s, &mut out);
        // „In Bearbeitung von mir“ oder von jemand anderem?
        let own = s.setting("team_name").unwrap_or_default();
        let names: std::collections::HashMap<i64, String> =
            s.accounts()?.into_iter().map(|a| (a.id, a.name)).collect();
        for row in out.iter_mut().filter(|r| !r.handler.is_empty()) {
            let me = if own.is_empty() {
                names.get(&row.account_id).map(String::as_str).unwrap_or("")
            } else {
                own.as_str()
            };
            row.handled_by_me = row.handler.eq_ignore_ascii_case(me);
        }
        Ok(out)
    }
}

#[uniffi::export]
impl MailEngine {
    /// Öffnet eine Nachricht. Große Mails werden bei Bedarf vom Server nachgeladen.
    pub fn message(&self, message_id: i64, dark: bool) -> Result<MessageDetail> {
        self.message_detail(message_id, dark, false)
    }

    /// Dieselbe Mail, aber mit ihren Bildern aus dem Internet (nur für dieses eine Mal).
    /// Der Absender kann dadurch sehen, dass die Mail geöffnet wurde.
    pub fn message_with_images(&self, message_id: i64, dark: bool) -> Result<MessageDetail> {
        self.message_detail(message_id, dark, true)
    }

    /// Bilder dieses Absenders künftig immer laden (oder das Vertrauen wieder entziehen).
    pub fn trust_images(&self, sender_email: String, trusted: bool) -> Result<()> {
        let email = sender_email.trim().to_lowercase();
        if email.is_empty() {
            return Ok(());
        }
        let s = self.store();
        let key = format!("trusted_images:{email}");
        if trusted {
            s.set_setting(&key, "1")
        } else {
            s.delete_setting(&key)
        }
    }

    fn message_detail(&self, message_id: i64, dark: bool, images: bool) -> Result<MessageDetail> {
        let (row, account, raw) = self.loaded(message_id)?;
        // Erst holen, dann öffnen: Das Öffnen braucht die Datenbank selbst noch einmal.
        let stored = self.reader().raw(message_id)?;
        let protection = match stored {
            Some(stored) => self.unlocked(account.id, stored).1,
            None => Protection::default(),
        };
        let theme = self.theme(dark);
        let (sender_trusted, own_names, own_addresses) = {
            let s = self.reader();
            let trusted = s
                .setting(&format!("trusted_images:{}", row.from_email.to_lowercase()))
                .is_some();
            let names: std::collections::HashSet<String> = s
                .accounts()?
                .iter()
                .filter(|a| a.kind == AccountKind::Imap && !a.name.trim().is_empty())
                .map(|a| a.name.trim().to_lowercase())
                .collect();
            (trusted, names, s.own_addresses()?)
        };
        let rendered = mime::render(
            &raw,
            &theme.colors,
            &theme.typography,
            dark,
            images || sender_trusted,
        );
        // Kai 30.12.2026: weitergeleitete HTML-Mails (Rundschreiben mit Download-Links) im Original
        // zeigen; die aufgeräumte Textansicht verlor dort Links und den Inhalt der Weiterleitung.
        let has_html = mime::parse(&raw)
            .and_then(|m| m.html_part(0).map(|p| matches!(p.body, mail_parser::PartType::Html(_))))
            .unwrap_or(false);
        let warnings = mime::parse(&raw)
            .map(|m| {
                let html = m
                    .html_part(0)
                    .filter(|p| matches!(p.body, mail_parser::PartType::Html(_)))
                    .and_then(|_| m.body_html(0))
                    .map(|h| h.into_owned());
                safety::warnings(&m, html.as_deref(), &own_names, &own_addresses)
            })
            .unwrap_or_default();
        let sender = if row.from_name.trim().is_empty() || row.from_name.contains('@') {
            format::name_from_email(&row.from_email)
        } else {
            row.from_name.clone()
        };
        let unsubscribe = {
            let t = crate::unsubscribe::targets(&raw);
            if !t.any() {
                UnsubscribeWay::None
            } else if self
                .store()
                .setting(&unsubscribed_key(&row.from_email))
                .is_some()
            {
                UnsubscribeWay::Done
            } else if t.one_click {
                UnsubscribeWay::OneClick
            } else if t.mailto.is_some() {
                UnsubscribeWay::Mail
            } else {
                UnsubscribeWay::Web
            }
        };
        // Ein Fehler beim Erkennen darf das Öffnen der Mail nie verhindern.
        let event_hint = self
            .hint_of(&row, &rendered.plain_text, &sender)
            .unwrap_or(None);
        // Auch nachdem die Terminfrage erledigt ist (eingetragen, angepasst oder abgewinkt), bleibt die
        // Kontaktfrage stehen, bis sie selbst beantwortet ist.
        let asked = event_hint.is_some()
            || crate::calendar::hint_state(&self.store(), row.id).ok().flatten().is_some();
        let contact_hint = if asked {
            self.contact_hint_of(&row, &rendered.plain_text).unwrap_or(None)
        } else {
            None
        };
        Ok(MessageDetail {
            id: row.id,
            subject: if row.subject.is_empty() {
                "(Kein Betreff)".into()
            } else {
                row.subject.clone()
            },
            initials: format::initials(&sender),
            avatar_color: format::avatar_color(&row.from_email),
            sender,
            sender_email: row.from_email.clone(),
            to: rendered.to,
            cc: rendered.cc,
            date_long: format::long_date(row.date),
            html_document: rendered.html_document,
            clean_document: {
                let forward = crate::clean::is_forward(&row.subject, &rendered.plain_text);
                if forward && has_html {
                    String::new()
                } else {
                    mime::clean_document(&rendered.plain_text, forward, &theme.colors, &theme.typography, dark)
                }
            },
            plain_text: rendered.plain_text,
            attachments: rendered.attachments,
            remote_content_blocked: rendered.remote_blocked,
            remote_content_loaded: rendered.remote_loaded,
            sender_trusted,
            warnings,
            unread: !row.seen,
            flagged: row.flagged,
            unsubscribe,
            event_hint,
            contact_hint,
            invitation: self.invitation_of(&row, &raw),
            protection,
        })
    }

    /// Bestellt den Newsletter ab, zu dem diese Mail gehört: mit einem Klick, wenn der Absender das
    /// unterstützt, sonst mit einer Abmelde-Mail. Gibt es nur eine Abmeldeseite, nennt das Ergebnis
    /// ihre Adresse, und die App öffnet sie im Browser.
    pub fn unsubscribe(&self, message_id: i64) -> Result<UnsubscribeOutcome> {
        let (row, account, raw) = self.loaded(message_id)?;
        let targets = crate::unsubscribe::targets(&raw);
        let who = if row.from_name.is_empty() {
            row.from_email.clone()
        } else {
            row.from_name.clone()
        };
        let remember = || {
            let _ = self.store().set_setting(
                &unsubscribed_key(&row.from_email),
                &chrono::Utc::now().timestamp().to_string(),
            );
        };
        if let (true, Some(url)) = (targets.one_click, &targets.https) {
            if account.kind == AccountKind::Imap {
                crate::unsubscribe::one_click(url)?;
            }
            remember();
            return Ok(UnsubscribeOutcome {
                message: format!("Abgemeldet von {who}"),
                open_url: String::new(),
            });
        }
        if let Some((address, subject)) = targets.mailto {
            self.send(Draft {
                account_id: row.account_id,
                kind: DraftKind::New,
                original_id: 0,
                to: address,
                cc: String::new(),
                bcc: String::new(),
                subject,
                body: "unsubscribe".into(),
                attachments: vec![],
                history_label: String::new(),
                history_text: String::new(),
                draft_id: 0,
                body_html: String::new(),
            })?;
            remember();
            return Ok(UnsubscribeOutcome {
                message: format!("Abmeldung an {who} geschickt"),
                open_url: String::new(),
            });
        }
        if let Some(url) = targets.https {
            return Ok(UnsubscribeOutcome {
                message: "Die Abmeldeseite öffnet sich im Browser.".into(),
                open_url: url,
            });
        }
        Err(Mail42Error::InvalidInput(
            "Diese Mail bietet keine Abmeldung an.".into(),
        ))
    }

    /// Bedenkzeit nach „Senden“ in Sekunden (Standard 10, 0 = sofort senden).
    pub fn undo_send_seconds(&self) -> u32 {
        crate::outbox::undo_seconds(&self.store())
    }

    pub fn set_undo_send_seconds(&self, seconds: u32) -> Result<()> {
        crate::outbox::set_undo_seconds(&self.store(), seconds)
    }

    /// „Senden“ mit Bedenkzeit: Die Mail wartet [`Self::undo_send_seconds`] im Postausgang und lässt
    /// sich so lange mit [`Self::cancel_outbox`] zurückholen. Danach verschickt sie [`Self::send_due`].
    pub fn send_with_undo(&self, draft: Draft) -> Result<OutboxEntry> {
        let s = self.store();
        s.account(draft.account_id)?;
        let due = Local::now().timestamp() + i64::from(crate::outbox::undo_seconds(&s));
        crate::outbox::add(&s, draft, due, true)
    }

    /// „Später senden“: Die Mail geht zum Zeitpunkt `at` (Unix-Sekunden) raus, sofern Mail42 dann läuft,
    /// sonst beim nächsten Start.
    pub fn send_later(&self, draft: Draft, at: i64) -> Result<OutboxEntry> {
        let s = self.store();
        s.account(draft.account_id)?;
        if at <= Local::now().timestamp() {
            return Err(Mail42Error::InvalidInput(
                "Der Zeitpunkt liegt in der Vergangenheit.".into(),
            ));
        }
        drop(s);
        // Kai 30.12.2026: eine geplante Mail liegt unter „Geplant“, nicht mehr in „Entwürfe“.
        let mut draft = draft;
        if draft.draft_id != 0 && self.drop_saved_draft(draft.draft_id) {
            draft.draft_id = 0;
        }
        crate::outbox::add(&self.store(), draft, at, false)
    }

    /// Gespeicherten Entwurf aus „Entwürfe“ nehmen (Server und hier). Falsch, wenn der Server gerade
    /// nicht erreichbar ist: dann verschwindet er wie bisher beim Senden.
    fn drop_saved_draft(&self, id: i64) -> bool {
        let found = {
            let s = self.store();
            match (s.message(id), s.folder_path_of(id)) {
                (Ok(row), Ok(path)) => s.account(row.account_id).ok().map(|a| (row, path, a)),
                _ => None,
            }
        };
        let Some((row, path, account)) = found else { return true };
        if account.kind == AccountKind::Imap && imap_sync::remove_draft(&self.store, &account, &path, row.uid).is_err() {
            return false;
        }
        let s = self.store();
        drafts::forget(&s, &s.message_id_header(row.id));
        let _ = s.delete_messages(&[row.id]);
        true
    }

    /// Vorschläge für „Später senden“, passend zur Uhrzeit.
    pub fn send_later_options(&self) -> Vec<LaterOption> {
        crate::outbox::options(Local::now().timestamp())
    }

    /// Alles, was im Postausgang wartet, das Nächste zuerst.
    pub fn outbox(&self) -> Vec<OutboxEntry> {
        let now = Local::now().timestamp();
        crate::outbox::all(&self.store())
            .iter()
            .map(|w| crate::outbox::entry(w, now))
            .collect()
    }

    /// Holt eine wartende Mail zurück und gibt sie zum Weiterschreiben heraus.
    pub fn cancel_outbox(&self, id: i64) -> Result<Draft> {
        crate::outbox::take(&self.store(), id)
    }

    /// Eine wartende Mail sofort senden. Danach [`Self::send_due`] aufrufen.
    pub fn send_outbox_now(&self, id: i64) -> Result<()> {
        crate::outbox::hurry(&self.store(), id, Local::now().timestamp())
    }

    /// Verschickt alles, was im Postausgang fällig ist. Die App ruft das alle paar Sekunden auf,
    /// solange etwas wartet, und einmal beim Start.
    /// Das Netz ist zurück: alles, was ohne Verbindung im Postausgang gewartet hat, ist sofort dran.
    pub fn network_back(&self) -> OutboxReport {
        imap_sync::forget_connections();
        let now = Local::now().timestamp();
        for w in crate::outbox::all(&self.store()) {
            if !w.error.is_empty() && !w.undo {
                let _ = crate::outbox::hurry(&self.store(), w.id, now);
            }
        }
        let _ = self.push_changes();
        self.send_due()
    }

    pub fn send_due(&self) -> OutboxReport {
        let now = Local::now().timestamp();
        let due = crate::outbox::due(&self.store(), now);
        let mut report = OutboxReport::default();
        for mut waiting in due {
            let who = waiting.draft.to.clone();
            // Hat die Ursprungsmail inzwischen eine neue Nummer (Abgleich, verschoben), über ihre Message-ID suchen.
            if waiting.draft.original_id != 0 && !waiting.original_mid.is_empty() {
                let s = self.store();
                if s.message(waiting.draft.original_id).is_err() {
                    if let Ok(Some(found)) = s.find_moved(waiting.draft.account_id, -1, &waiting.original_mid) {
                        waiting.draft.original_id = found;
                    } else if let Ok(accounts) = s.accounts() {
                        for a in accounts {
                            if let Ok(Some(found)) = s.find_moved(a.id, -1, &waiting.original_mid) {
                                waiting.draft.original_id = found;
                                break;
                            }
                        }
                    }
                }
            }
            match self.send(waiting.draft) {
                Ok(outcome) => {
                    let _ = crate::outbox::done(&self.store(), waiting.id);
                    report.sent.push(outcome.message);
                }
                // Offline nutzbar: Ohne Netz wartet die Mail still im Postausgang und geht von selbst
                // raus, sobald die Verbindung zurück ist. Gesagt wird das nur einmal.
                Err(e @ Mail42Error::Connection(_)) => {
                    let first = waiting.error.is_empty();
                    let _ = crate::outbox::offline(&self.store(), waiting.id, &e.to_string(), now);
                    if first {
                        report.failed.push(format!(
                            "Gerade keine Verbindung. Die Mail an {who} wartet im Postausgang und geht von selbst raus, sobald das Netz wieder da ist."
                        ));
                    }
                }
                Err(e) => {
                    let text = e.to_string();
                    let _ = crate::outbox::failed(&self.store(), waiting.id, &text, now);
                    report.failed.push(format!(
                        "Die Mail an {who} ging nicht raus: {text} Mail42 versucht es in 5 Minuten wieder."
                    ));
                }
            }
        }
        report.waiting = crate::outbox::all(&self.store()).len() as u32;
        report
    }

    /// Die Textbausteine für häufige Antworten. Beim ersten Mal stehen drei Beispiele drin.
    pub fn snippets(&self) -> Vec<TextSnippet> {
        crate::snippets::all(&self.store())
    }

    /// Legt einen Textbaustein an (leere `id`) oder ändert ihn.
    pub fn save_snippet(&self, snippet: TextSnippet) -> Result<TextSnippet> {
        crate::snippets::save(&self.store(), snippet)
    }

    pub fn delete_snippet(&self, id: String) -> Result<()> {
        crate::snippets::delete(&self.store(), &id)
    }

    /// Der Text eines Bausteins zum Einfügen: `{vorname}` und `{name}` kommen vom ersten Empfänger
    /// aus `to`, `{datum}` ist heute.
    pub fn snippet_text(&self, id: String, to: String) -> Result<String> {
        let snippet = self
            .snippets()
            .into_iter()
            .find(|s| s.id == id)
            .ok_or_else(|| {
                Mail42Error::InvalidInput("Den Textbaustein gibt es nicht mehr.".into())
            })?;
        let today = chrono::Local::now().format("%d.%m.%Y").to_string();
        Ok(crate::snippets::fill(
            &snippet.text,
            &to.replace(',', ";"),
            &today,
        ))
    }

    /// Die Mail als Dokument zum Drucken: immer hell, oben ein Kopf mit Absender, Empfängern,
    /// Datum und Betreff. Bilder aus dem Internet bleiben wie im Lesebereich gesperrt.
    pub fn print_document(&self, message_id: i64) -> Result<String> {
        let (row, _account, raw) = self.loaded(message_id)?;
        let theme = self.theme(false);
        let rendered = mime::render(&raw, &theme.colors, &theme.typography, false, false);
        let esc = compose::escape;
        let from = if row.from_name.is_empty() {
            esc(&row.from_email)
        } else {
            format!("{} &lt;{}&gt;", esc(&row.from_name), esc(&row.from_email))
        };
        let mut lines = vec![("Von", from)];
        if !rendered.to.is_empty() {
            lines.push(("An", esc(&rendered.to.join(", "))));
        }
        if !rendered.cc.is_empty() {
            lines.push(("Kopie", esc(&rendered.cc.join(", "))));
        }
        lines.push(("Datum", esc(&format::long_date(row.date))));
        if !rendered.attachments.is_empty() {
            let names: Vec<String> = rendered.attachments.iter().map(|a| esc(&a.name)).collect();
            lines.push(("Anhänge", names.join(", ")));
        }
        let subject = if row.subject.is_empty() {
            "(Kein Betreff)".to_string()
        } else {
            esc(&row.subject)
        };
        let rows: String = lines
            .iter()
            .map(|(k, v)| {
                format!(
                    "<tr><td style=\"padding:1px 14px 1px 0;color:#666;vertical-align:top;white-space:nowrap\">{k}</td><td style=\"padding:1px 0\">{v}</td></tr>"
                )
            })
            .collect();
        let head = format!(
            "<div style=\"font-family:'Segoe UI',Arial,sans-serif;color:#111;background:#fff;padding:0 0 12px 0;margin:0 0 16px 0;border-bottom:1px solid #999\">\
<div style=\"font-size:18px;font-weight:600;margin:0 0 8px 0\">{subject}</div>\
<table style=\"font-size:12.5px;border-collapse:collapse\">{rows}</table></div>"
        );
        let marker = "<div class=\"m42-wrap\">";
        Ok(rendered
            .html_document
            .replacen(marker, &format!("{marker}{head}"), 1))
    }

    /// Inhalt des n-ten Anhangs einer Nachricht (Reihenfolge wie in `MessageDetail.attachments`).
    pub fn attachment(&self, message_id: i64, index: u32) -> Result<AttachmentData> {
        let (_row, _account, raw) = self.loaded(message_id)?;
        let (name, data) = mime::attachment(&raw, index as usize)
            .ok_or_else(|| Mail42Error::NotFound(format!("Anhang {index}")))?;
        // Keine Pfadbestandteile aus fremden Mails übernehmen.
        let name = name
            .rsplit(['/', '\\'])
            .next()
            .unwrap_or("Anhang")
            .to_string();
        Ok(AttachmentData { name, data })
    }

    /// Welche Office-Ansicht ein Anhang bekommt („docx“, „sheet“, „pptx“ …), leer = keine (Kai 15.12.2026).
    pub fn office_kind(&self, name: String, mime: String) -> String {
        crate::office::kind(&name, &mime).to_string()
    }

    /// Word, Excel, PowerPoint, OpenDocument, CSV, RTF oder Text als ruhige HTML-Seite zum Lesen in der App.
    /// Ohne Skripte, Bilder stecken als data:-Adressen darin. Nichts verlässt das Gerät.
    pub fn office_html(&self, message_id: i64, index: u32, dark: bool) -> Result<String> {
        let a = self.attachment(message_id, index)?;
        crate::office::to_html(&a.name, "", &a.data, dark).map_err(Mail42Error::InvalidInput)
    }

    /// Wie [`Self::office_html`], aber für Dateien, die schon auf dem Gerät liegen (Name und Inhalt).
    pub fn office_html_bytes(&self, name: String, data: Vec<u8>, dark: bool) -> Result<String> {
        crate::office::to_html(&name, "", &data, dark).map_err(Mail42Error::InvalidInput)
    }

    /// Alle Anhänge auf einen Blick, die neuesten zuerst. `search` sucht im Dateinamen, im Absender
    /// und im Betreff. Mails aus Papierkorb und Spam bleiben draußen, ebenso Bilder aus Signaturen.
    pub fn attachment_overview(&self, search: Option<String>) -> Result<Vec<AttachmentEntry>> {
        let s = self.store();
        let rows = s.list(&MessageFilter::Attachments, None, 400)?;
        let words: Vec<String> = search
            .unwrap_or_default()
            .to_lowercase()
            .split_whitespace()
            .map(str::to_string)
            .collect();
        let now = Local::now();
        let mut out = vec![];
        for m in rows {
            // Große Mails, die noch nicht ganz geladen sind, erscheinen, sobald sie einmal geöffnet wurden.
            let Some(raw) = s.raw(m.id)? else { continue };
            let sender = if matches!(m.role, FolderRole::Sent | FolderRole::Drafts) {
                format!("An: {}", m.to_list.split(',').next().unwrap_or(""))
            } else if m.from_name.is_empty() {
                m.from_email.clone()
            } else {
                m.from_name.clone()
            };
            for a in mime::overview_attachments(&raw) {
                // Keine Pfadbestandteile aus fremden Mails übernehmen.
                let name = a
                    .name
                    .rsplit(['/', '\\'])
                    .next()
                    .unwrap_or("Anhang")
                    .to_string();
                let hay = format!("{name} {sender} {}", m.subject).to_lowercase();
                if !words.iter().all(|w| hay.contains(w)) {
                    continue;
                }
                out.push(AttachmentEntry {
                    message_id: m.id,
                    index: a.index as u32,
                    kind: attachment_kind(&name, &a.mime_type).into(),
                    name,
                    mime_type: a.mime_type,
                    size_label: format::size(a.size),
                    sender: sender.clone(),
                    subject: m.subject.clone(),
                    date_label: format::list_date(m.date, now),
                    timestamp: m.date,
                });
            }
        }
        Ok(out)
    }

    pub fn set_read(&self, message_id: i64, read: bool) -> Result<()> {
        self.change_flags(message_id, Some(read), None)
    }

    pub fn set_flagged(&self, message_id: i64, flagged: bool) -> Result<()> {
        self.change_flags(message_id, None, Some(flagged))
    }

    /// Mehrere Mails auf einmal als gelesen oder ungelesen markieren.
    pub fn set_read_many(&self, message_ids: Vec<i64>, read: bool) -> Result<()> {
        for id in message_ids {
            self.change_flags(id, Some(read), None)?;
        }
        Ok(())
    }

    pub fn set_flagged_many(&self, message_ids: Vec<i64>, flagged: bool) -> Result<()> {
        for id in message_ids {
            self.change_flags(id, None, Some(flagged))?;
        }
        Ok(())
    }

    /// Mails anheften (bleiben oben in der Liste) oder wieder lösen. Liegt als Schlüsselwort
    /// am Server, damit es auf allen Geräten gilt.
    pub fn set_pinned(&self, message_ids: Vec<i64>, pinned: bool) -> Result<()> {
        let mut unflag = vec![];
        let s = self.store();
        for id in message_ids {
            let row = s.message(id)?;
            let mut keywords: Vec<String> = row
                .keywords
                .split('\n')
                .filter(|k| !k.is_empty() && !k.eq_ignore_ascii_case(crate::team::PIN))
                .map(str::to_string)
                .collect();
            if pinned {
                keywords.push(crate::team::PIN.to_string());
            }
            s.set_keywords(id, &keywords)?;
            if s.account(row.account_id)?.kind == AccountKind::Imap {
                s.queue_keyword(id, crate::team::PIN, pinned)?;
            }
            // Lösen nimmt auch die Fahne weg, sonst bliebe die Mail oben (siehe `row`).
            if !pinned && row.flagged {
                unflag.push(id);
            }
        }
        drop(s);
        for id in unflag {
            self.change_flags(id, None, Some(false))?;
        }
        Ok(())
    }

    // ---------- Kategorien und Bearbeitungsstand ----------

    /// Kategorien zur Auswahl: die üblichen und alle, die schon vergeben sind.
    pub fn category_names(&self) -> Result<Vec<String>> {
        let mut names: Vec<String> = ["Wichtig", "Kunde", "Rechnung", "Intern", "Privat"]
            .iter()
            .map(|n| n.to_string())
            .collect();
        for (name, _) in self.store().categories()? {
            if !names.contains(&name) {
                names.push(name);
            }
        }
        Ok(names)
    }

    /// Eine Kategorie an Mails setzen oder wegnehmen. Sie liegt auf dem Server, alle sehen sie.
    pub fn set_category(&self, message_ids: Vec<i64>, name: String, on: bool) -> Result<()> {
        let name = name.trim().to_string();
        if name.is_empty()
            || name.chars().count() > 40
            || name.contains(['\n', '\r'])
            || name.starts_with(['$', '\\'])
            || crate::team::is_internal(&name)
        {
            return Err(Mail42Error::InvalidInput(
                "Der Name der Kategorie darf höchstens 40 Zeichen haben und nicht mit $ beginnen."
                    .into(),
            ));
        }
        let s = self.store();
        for id in message_ids {
            let row = s.message(id)?;
            let mut keywords: Vec<String> = row
                .keywords
                .split('\n')
                .filter(|k| !k.is_empty() && *k != name)
                .map(str::to_string)
                .collect();
            if on {
                keywords.push(name.clone());
            }
            s.set_keywords(id, &keywords)?;
            if s.account(row.account_id)?.kind == AccountKind::Imap {
                if on {
                    s.queue_keyword(id, &crate::team::encode(&name), true)?;
                } else {
                    for atom in crate::team::category_atoms(&name) {
                        s.queue_keyword(id, &atom, false)?;
                    }
                }
            }
        }
        Ok(())
    }

    /// Der eigene Name für „in Bearbeitung von …“. Leer = Name des Kontos.
    pub fn team_name(&self) -> String {
        self.store().setting("team_name").unwrap_or_default()
    }

    pub fn set_team_name(&self, name: String) -> Result<()> {
        let name = name.trim();
        if name.chars().count() > 30 || name.contains(['\n', '\r']) {
            return Err(Mail42Error::InvalidInput(
                "Der Name darf höchstens 30 Zeichen haben.".into(),
            ));
        }
        self.store().set_setting("team_name", name)
    }

    /// Bearbeitungsstand setzen. „In Arbeit“ und „Erledigt“ tragen den eigenen Namen ein,
    /// „Offen“ nimmt Stand und Namen wieder weg. Gibt einen Satz für die Meldung zurück.
    pub fn set_work_state(&self, message_ids: Vec<i64>, state: WorkState) -> Result<String> {
        let count = self.write_work_state(message_ids, state, None)?;
        let what = match state {
            WorkState::Open => "wieder offen",
            WorkState::InProgress => "in Arbeit",
            WorkState::Done => "erledigt",
        };
        Ok(if count == 1 {
            format!("Mail ist {what}")
        } else {
            format!("{count} Mails sind {what}")
        })
    }

    /// Kolleginnen und Kollegen, denen man eine Mail zuweisen kann: alle Namen, die schon an
    /// einer Mail stehen, und alle, denen von diesem Rechner aus schon etwas zugewiesen wurde.
    /// Der eigene Name ist nicht dabei.
    pub fn team_members(&self) -> Result<Vec<String>> {
        let own = self.team_name();
        let s = self.store();
        let mut names: Vec<String> = s
            .setting("team_members")
            .unwrap_or_default()
            .split('\n')
            .map(str::to_string)
            .collect();
        names.extend(s.handlers()?);
        let mine: Vec<String> = if own.is_empty() {
            s.accounts()?.into_iter().map(|a| a.name).collect()
        } else {
            vec![own]
        };
        let mut out: Vec<String> = vec![];
        for n in names {
            let n = n.trim().to_string();
            if n.is_empty()
                || mine.iter().any(|m| m.eq_ignore_ascii_case(&n))
                || out.iter().any(|o| o.eq_ignore_ascii_case(&n))
            {
                continue;
            }
            out.push(n);
        }
        out.sort_by_key(|n| n.to_lowercase());
        Ok(out)
    }

    /// Weist Mails einer Kollegin oder einem Kollegen zu: Die Mail ist dann „in Arbeit“ und
    /// trägt deren Namen. Der Name wird für das nächste Mal gemerkt.
    pub fn assign_messages(&self, message_ids: Vec<i64>, name: String) -> Result<String> {
        let name = name.trim().to_string();
        if name.is_empty() || name.chars().count() > 30 || name.contains(['\n', '\r']) {
            return Err(Mail42Error::InvalidInput(
                "Bitte einen Namen mit höchstens 30 Zeichen angeben.".into(),
            ));
        }
        let count = self.write_work_state(message_ids, WorkState::InProgress, Some(&name))?;
        {
            let s = self.store();
            let saved = s.setting("team_members").unwrap_or_default();
            if !saved.split('\n').any(|n| n.eq_ignore_ascii_case(&name)) {
                let all = if saved.is_empty() {
                    name.clone()
                } else {
                    format!("{saved}\n{name}")
                };
                s.set_setting("team_members", &all)?;
            }
        }
        Ok(if count == 1 {
            format!("Mail ist {name} zugewiesen")
        } else {
            format!("{count} Mails sind {name} zugewiesen")
        })
    }

    /// Warnung vor einer doppelten Antwort: Leer, wenn niemand anderes an der Mail sitzt.
    pub fn reply_warning(&self, message_id: i64) -> Result<String> {
        let s = self.store();
        let row = s.message(message_id)?;
        let (state, who) = crate::team::read(&row.keywords);
        let own = s.setting("team_name").unwrap_or_default();
        let me = if own.is_empty() {
            s.account(row.account_id)?.name
        } else {
            own
        };
        if who.is_empty() || who.eq_ignore_ascii_case(&me) {
            return Ok(String::new());
        }
        Ok(match state {
            WorkState::Open => String::new(),
            WorkState::InProgress => format!("{who} bearbeitet diese Mail gerade."),
            WorkState::Done => format!("{who} hat diese Mail schon erledigt."),
        })
    }

    // ---------- Verschlüsselung (OpenPGP) ----------

    /// Alle bekannten Schlüssel, die eigenen zuerst.
    pub fn pgp_keys(&self) -> Result<Vec<PgpKey>> {
        Ok(self.store().pgp_keys()?.iter().map(pgp_key).collect())
    }

    /// Der eigene Schlüssel eines Kontos, falls eingerichtet.
    pub fn pgp_own_key(&self, account_id: i64) -> Result<Option<PgpKey>> {
        Ok(self
            .store()
            .pgp_keys()?
            .iter()
            .find(|k| k.account_id == Some(account_id))
            .map(pgp_key))
    }

    /// Erzeugt ein Schlüsselpaar für das Konto. Der geheime Teil geht in den Schlüsselbund.
    pub fn pgp_create_key(&self, account_id: i64) -> Result<PgpKey> {
        if self.pgp_own_key(account_id)?.is_some() {
            return Err(Mail42Error::InvalidInput(
                "Für dieses Konto gibt es schon einen Schlüssel.".into(),
            ));
        }
        let s = self.store();
        let account = s.account(account_id)?;
        let new = crate::pgp::generate(&account.name, &account.email)?;
        let info = crate::pgp::read_public(&new.public)?;
        secrets::set_password(&s, pgp_secret_id(account_id), &new.secret)?;
        s.put_pgp_key(&info, Some(account_id), Local::now().timestamp())?;
        drop(s);
        self.pgp_own_key(account_id)?
            .ok_or_else(|| Mail42Error::InvalidInput("Schlüssel wurde nicht gespeichert.".into()))
    }

    /// Öffentlicher Schlüssel als Text, zum Weitergeben an andere.
    pub fn pgp_public_text(&self, fingerprint: String) -> Result<String> {
        self.store()
            .pgp_keys()?
            .into_iter()
            .find(|k| k.fingerprint == fingerprint)
            .map(|k| k.armored)
            .ok_or_else(|| Mail42Error::InvalidInput("Diesen Schlüssel gibt es nicht.".into()))
    }

    /// Geheimer Schlüssel eines Kontos als Text, für die Sicherung oder den Umzug auf ein anderes
    /// Gerät. Wer diesen Text hat, kann alle Mails lesen.
    pub fn pgp_secret_text(&self, account_id: i64) -> Result<String> {
        secrets::password(&self.store(), pgp_secret_id(account_id)).map_err(|_| {
            Mail42Error::InvalidInput("Für dieses Konto ist kein Schlüssel eingerichtet.".into())
        })
    }

    /// Nimmt den öffentlichen Schlüssel eines Kontakts auf (Text mit „BEGIN PGP PUBLIC KEY“).
    pub fn pgp_import_public(&self, text: String) -> Result<PgpKey> {
        if text.contains("PRIVATE KEY BLOCK") {
            return Err(Mail42Error::InvalidInput(
                "Das ist ein geheimer Schlüssel. Den liest du beim eigenen Konto ein.".into(),
            ));
        }
        let info = crate::pgp::read_public(&text)?;
        if info.emails.is_empty() {
            return Err(Mail42Error::InvalidInput(
                "In dem Schlüssel steht keine Mailadresse.".into(),
            ));
        }
        let s = self.store();
        s.put_pgp_key(&info, None, Local::now().timestamp())?;
        let row = s
            .pgp_keys()?
            .into_iter()
            .find(|k| k.fingerprint == info.fingerprint)
            .ok_or_else(|| {
                Mail42Error::InvalidInput("Schlüssel wurde nicht gespeichert.".into())
            })?;
        Ok(pgp_key(&row))
    }

    /// Liest einen gesicherten geheimen Schlüssel für ein Konto ein (Umzug von einem anderen
    /// Gerät oder Programm). Ein schon vorhandener Schlüssel des Kontos wird ersetzt.
    pub fn pgp_import_secret(&self, account_id: i64, text: String) -> Result<PgpKey> {
        let info = crate::pgp::public_of_secret(&text)?;
        let s = self.store();
        let account = s.account(account_id)?;
        if !info.emails.contains(&account.email.to_lowercase()) {
            return Err(Mail42Error::InvalidInput(format!(
                "Der Schlüssel gehört nicht zu {}.",
                account.email
            )));
        }
        for old in s.pgp_keys()? {
            if old.account_id == Some(account_id) && old.fingerprint != info.fingerprint {
                s.delete_pgp_key(&old.fingerprint)?;
            }
        }
        secrets::set_password(&s, pgp_secret_id(account_id), text.trim())?;
        s.put_pgp_key(&info, Some(account_id), Local::now().timestamp())?;
        drop(s);
        self.pgp_own_key(account_id)?
            .ok_or_else(|| Mail42Error::InvalidInput("Schlüssel wurde nicht gespeichert.".into()))
    }

    /// Entfernt einen Schlüssel. Beim eigenen Schlüssel verschwindet auch der geheime Teil:
    /// Damit verschlüsselte Mails sind danach ohne Sicherung nicht mehr lesbar.
    pub fn pgp_remove_key(&self, fingerprint: String) -> Result<()> {
        let s = self.store();
        if let Some(key) = s.pgp_keys()?.iter().find(|k| k.fingerprint == fingerprint) {
            if let Some(account_id) = key.account_id {
                secrets::delete_password(&s, pgp_secret_id(account_id));
            }
        }
        s.delete_pgp_key(&fingerprint)
    }

    /// Legt eine verschlüsselte, unterschriebene Beispiel-Mail ins Demo-Postfach, damit man das
    /// Schloss einmal sieht, ohne dass jemand mitmachen muss. Legt dafür bei Bedarf den eigenen
    /// Schlüssel an. Gibt die Nummer der neuen Mail zurück.
    pub fn pgp_example_mail(&self, account_id: i64) -> Result<i64> {
        let account = self.store().account(account_id)?;
        if account.kind != AccountKind::Demo {
            return Err(Mail42Error::InvalidInput(
                "Die Beispiel-Mail gibt es nur im Demo-Postfach.".into(),
            ));
        }
        let own = match self.pgp_own_key(account_id)? {
            Some(key) => key,
            None => self.pgp_create_key(account_id)?,
        };
        let own_public = self.pgp_public_text(own.fingerprint)?;
        let sender = crate::pgp::generate("Mail42 Beispiel", "beispiel@mail42.example")?;
        let s = self.store();
        // Frühere Beispiel-Schlüssel räumen, sonst sammeln sie sich an.
        for old in s.pgp_keys()? {
            if old.account_id.is_none() && old.emails == ["beispiel@mail42.example"] {
                s.delete_pgp_key(&old.fingerprint)?;
            }
        }
        let now = Local::now();
        s.put_pgp_key(
            &crate::pgp::read_public(&sender.public)?,
            None,
            now.timestamp(),
        )?;
        let inner = "Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: 8bit\r\n\r\nHallo,\r\n\r\ndiese Mail kam verschlüsselt und unterschrieben an. Unterwegs und auf dem Mailserver war sie nicht lesbar, und auch auf diesem Gerät liegt sie verschlüsselt. Geöffnet hat sie der Schlüssel deines Kontos.\r\n\r\nDas Schloss über der Mail zeigt dir das an.\r\n\r\nViele Grüße\r\nMail42\r\n";
        let sealed = crate::pgp::seal(&[own_public], Some(&sender.secret), inner.as_bytes())?;
        let raw = format!(
            "From: Mail42 Beispiel <beispiel@mail42.example>\r\nTo: {}\r\nSubject: Verschlüsselte Beispiel-Mail\r\nDate: {}\r\nMessage-ID: <pgp-beispiel-{}@mail42.example>\r\nMIME-Version: 1.0\r\nContent-Type: multipart/encrypted; protocol=\"application/pgp-encrypted\"; boundary=\"m42enc\"\r\n\r\n--m42enc\r\nContent-Type: application/pgp-encrypted\r\n\r\nVersion: 1\r\n--m42enc\r\nContent-Type: application/octet-stream; name=\"encrypted.asc\"\r\n\r\n{sealed}\r\n--m42enc--\r\n",
            account.email,
            now.to_rfc2822(),
            now.timestamp_millis()
        );
        let folder = s
            .folders(account_id)?
            .into_iter()
            .find(|f| f.role == FolderRole::Inbox)
            .ok_or_else(|| Mail42Error::NotFound("Posteingang".into()))?;
        let parsed = mime::summarize(raw.as_bytes(), now.timestamp());
        s.insert_message(
            account_id,
            folder.id,
            &crate::store::NewMessage {
                uid: s.next_local_uid(folder.id)?,
                parsed: &parsed,
                seen: false,
                flagged: false,
                answered: false,
                keywords: &[],
                raw: Some(raw.as_bytes()),
            },
        )?;
        s.find_by_message_id(folder.id, &parsed.message_id)?
            .ok_or_else(|| Mail42Error::NotFound("Beispiel-Mail".into()))
    }

    /// Welche der Empfänger noch keinen Schlüssel haben. Leer heißt: Die Mail kann an alle
    /// verschlüsselt werden.
    pub fn pgp_missing_keys(&self, recipients: Vec<String>) -> Result<Vec<String>> {
        let known: Vec<String> = self
            .store()
            .pgp_keys()?
            .into_iter()
            .flat_map(|k| k.emails)
            .collect();
        let mut missing: Vec<String> = vec![];
        for r in recipients {
            let r = r.trim().to_lowercase();
            if !r.is_empty() && !known.contains(&r) && !missing.contains(&r) {
                missing.push(r);
            }
        }
        Ok(missing)
    }

    // ---------- Zurückstellen ----------

    /// Stellt Mails zurück: Sie verschwinden aus allen Listen und kommen zum Zeitpunkt
    /// `until` (Unix-Sekunden) ungelesen wieder. Bis dahin stehen sie unter „Zurückgestellt“.
    /// Vorschläge für den Zeitpunkt liefert [`MailEngine::send_later_options`].
    pub fn snooze_messages(&self, message_ids: Vec<i64>, until: i64) -> Result<String> {
        let now = Local::now().timestamp();
        if until <= now {
            return Err(Mail42Error::InvalidInput(
                "Der Zeitpunkt liegt in der Vergangenheit.".into(),
            ));
        }
        let s = self.store();
        let mut count = 0;
        for id in message_ids {
            if s.message(id).is_ok() {
                s.snooze(id, until)?;
                count += 1;
            }
        }
        let when = crate::outbox::due_label(until, now);
        Ok(match count {
            0 => "Nichts zurückgestellt".into(),
            1 => format!("Zurückgestellt bis {}", lower_first(&when)),
            n => format!("{n} Mails zurückgestellt bis {}", lower_first(&when)),
        })
    }

    /// Holt zurückgestellte Mails sofort wieder in ihre Ordner.
    pub fn unsnooze_messages(&self, message_ids: Vec<i64>) -> Result<()> {
        let s = self.store();
        for id in message_ids {
            s.unsnooze(id)?;
        }
        Ok(())
    }

    /// Fällige Mails wieder einblenden und als ungelesen zeigen, damit sie auffallen.
    fn wake_snoozed(&self) {
        let now = Local::now().timestamp();
        let due: Vec<i64> = {
            let s = self.reader();
            s.snoozes()
                .unwrap_or_default()
                .into_iter()
                .filter(|(_, until)| *until <= now)
                .map(|(id, _)| id)
                .collect()
        };
        for id in due {
            let _ = self.store().unsnooze(id);
            let _ = self.change_flags(id, Some(false), None);
        }
    }

    // ---------- Löschen, Archivieren, Verschieben ----------

    /// In den Papierkorb legen. Was schon im Papierkorb liegt, wird endgültig gelöscht.
    /// Lokal sofort sichtbar; der Server folgt nach wenigen Sekunden, bis dahin
    /// nimmt [`MailEngine::undo_move`] alles zurück.
    pub fn delete_messages(&self, message_ids: Vec<i64>) -> Result<MoveOutcome> {
        self.relocate(message_ids, Relocate::Role(FolderRole::Trash))
    }

    pub fn archive_messages(&self, message_ids: Vec<i64>) -> Result<MoveOutcome> {
        self.relocate(message_ids, Relocate::Role(FolderRole::Archive))
    }

    /// In einen bestimmten Ordner verschieben (`folder:<id>` aus der Seitenleiste).
    pub fn move_messages(&self, message_ids: Vec<i64>, folder_key: String) -> Result<MoveOutcome> {
        let id = folder_key
            .strip_prefix("folder:")
            .and_then(|v| v.parse::<i64>().ok())
            .ok_or_else(|| Mail42Error::InvalidInput(format!("Kein Ordner: {folder_key}")))?;
        self.relocate(message_ids, Relocate::Folder(id))
    }

    /// Löschen oder Verschieben zurücknehmen. Liefert, wie viele Mails wieder da sind.
    pub fn undo_move(&self, message_ids: Vec<i64>) -> Result<u32> {
        let s = self.store();
        let mut n = 0;
        for id in message_ids {
            if s.undo_move(id)? {
                n += 1;
            }
        }
        Ok(n)
    }

    /// Legt einen neuen Ordner an (Kai 12.12.2026: auch Deep Thought soll das können). `parent_key` ist
    /// `folder:N` für einen Unterordner, leer für oben. Gibt den Schlüssel `folder:N` des neuen Ordners zurück.
    pub fn create_folder(&self, account_id: i64, name: String, parent_key: String) -> Result<String> {
        let name = name.trim().to_string();
        if name.is_empty() || name.chars().count() > 120 {
            return Err(Mail42Error::InvalidInput("Der Ordner braucht einen Namen.".into()));
        }
        let (account, parent) = {
            let s = self.store();
            let account = s.account(account_id)?;
            let parent = match parent_key.strip_prefix("folder:").and_then(|v| v.parse::<i64>().ok()) {
                Some(id) => {
                    let f = s.folder(id)?;
                    if f.account_id != account_id {
                        return Err(Mail42Error::InvalidInput("Der Oberordner gehört zu einem anderen Konto.".into()));
                    }
                    Some((f.path, f.delim, f.depth))
                }
                None => None,
            };
            // Gleichnamigen Ordner an derselben Stelle nicht doppelt anlegen.
            if let Some(f) = s.folders(account_id)?.into_iter().find(|f| {
                f.name.eq_ignore_ascii_case(&name)
                    && match &parent {
                        Some((p, d, _)) => f.path.starts_with(&format!("{p}{d}")),
                        // Server mit allem unter „INBOX.“: dort liegt ein Ordner „oben“ eine Ebene tiefer.
                        None => f.depth == 0 || (f.depth == 1 && f.path.to_uppercase().starts_with(&format!("INBOX{}", f.delim))),
                    }
            }) {
                return Ok(format!("folder:{}", f.id));
            }
            (account, parent)
        };
        let id = if account.kind == AccountKind::Imap {
            crate::imap_sync::create_folder(&self.store, &account, &name, parent)?
        } else if account.kind != AccountKind::Demo {
            return Err(Mail42Error::InvalidInput("Bei diesem Konto kann Mail42 noch keine Ordner anlegen.".into()));
        } else {
            let s = self.store();
            let (path, depth) = match &parent {
                Some((p, d, depth)) => (format!("{p}{d}{name}"), depth + 1),
                None => (name.clone(), 0),
            };
            s.upsert_folder(account_id, &path, &name, FolderRole::Other, depth, "/")?
        };
        Ok(format!("folder:{id}"))
    }

    /// Ordner, in die sich diese Nachricht verschieben lässt (gleiches Konto, ohne den aktuellen).
    pub fn move_targets(&self, message_id: i64) -> Result<Vec<SidebarItem>> {
        let s = self.store();
        let row = s.message(message_id)?;
        Ok(s.folders(row.account_id)?
            .into_iter()
            .filter(|f| f.id != row.folder_id && f.role != FolderRole::Drafts)
            .map(|f| SidebarItem {
                key: format!("folder:{}", f.id),
                title: f.name.clone(),
                icon: folder_icon(f.role),
                unread: 0,
                depth: f.depth,
                parent_key: String::new(),
                color: String::new(),
            })
            .collect())
    }

    /// Schreibt lokale Änderungen (gelesen, markiert, verschoben) zum Server.
    /// Schlägt das fehl, passiert es beim nächsten Abgleich.
    /// Verschobenes und Gelöschtes folgt erst nach der Bedenkzeit für „Rückgängig“.
    pub fn push_changes(&self) -> SyncReport {
        self.push(imap_sync::UNDO_SECONDS)
    }

    /// Wie [`MailEngine::push_changes`], aber ohne Bedenkzeit: alles sofort zum Server.
    /// Gedacht für das Beenden der App.
    pub fn flush_changes(&self) -> SyncReport {
        self.push(0)
    }

    // ---------- Schlaues ----------

    /// Schlägt für die Mails im Eingang passende Ordner vor. Gelernt wird aus dem, was schon
    /// abgelegt ist: Wo liegen frühere Mails desselben Absenders oder derselben Firma? Dazu
    /// Rechnungen und Newsletter, wenn es einen passenden Ordner gibt. Alles auf diesem Gerät.
    pub fn suggest_folders(&self) -> Result<Vec<FolderSuggestion>> {
        use std::collections::HashMap;
        let s = self.store();
        let now = Local::now();
        let mut out = vec![];
        for account in s.accounts()? {
            let folders = s.folders(account.id)?;
            let name_of: HashMap<i64, String> =
                folders.iter().map(|f| (f.id, f.name.clone())).collect();
            // Absender -> (Ordner -> Anzahl), ebenso für die Firma (Domain).
            let mut by_sender: HashMap<String, HashMap<i64, u32>> = HashMap::new();
            let mut by_domain: HashMap<String, HashMap<i64, u32>> = HashMap::new();
            for (email, folder, count) in s.filed_by_sender(account.id)? {
                if let Some(domain) = company_domain(&email) {
                    *by_domain
                        .entry(domain)
                        .or_default()
                        .entry(folder)
                        .or_default() += count;
                }
                *by_sender
                    .entry(email)
                    .or_default()
                    .entry(folder)
                    .or_default() += count;
            }
            let best = |m: &HashMap<i64, u32>| -> Option<(i64, u32)> {
                m.iter()
                    .map(|(f, c)| (*f, *c))
                    .max_by_key(|(f, c)| (*c, std::cmp::Reverse(*f)))
            };
            let by_name = |words: &[&str]| {
                folders.iter().find(|f| {
                    f.role == FolderRole::Other
                        && words.iter().any(|w| f.name.to_lowercase().contains(w))
                })
            };
            let invoices = by_name(&["rechnung", "beleg", "buchhaltung"]);
            let newsletters = by_name(&["newsletter", "später lesen"]);

            for m in s.list(&MessageFilter::AccountInbox(account.id), None, 500)? {
                let email = m.from_email.to_lowercase();
                let sender = if m.from_name.is_empty() {
                    m.from_email.clone()
                } else {
                    m.from_name.clone()
                };
                let mails = |n: u32| {
                    if n == 1 {
                        "1 Mail".to_string()
                    } else {
                        format!("{n} Mails")
                    }
                };
                let pick: Option<(i64, String)> =
                    if let Some((f, c)) = by_sender.get(&email).and_then(&best) {
                        Some((
                            f,
                            format!(
                                "{} von {sender} {} schon dort",
                                mails(c),
                                if c == 1 { "liegt" } else { "liegen" }
                            ),
                        ))
                    } else if let Some((f, c)) = company_domain(&email)
                        .and_then(|d| by_domain.get(&d))
                        .and_then(&best)
                        .filter(|(_, c)| *c >= 2)
                    {
                        Some((f, format!("{} derselben Firma liegen schon dort", mails(c))))
                    } else if let (true, Some(f)) = (m.is_invoice, invoices) {
                        Some((f.id, "Sieht nach einer Rechnung aus".to_string()))
                    } else if let (true, Some(f)) = (m.is_newsletter, newsletters) {
                        Some((f.id, "Ist ein Newsletter".to_string()))
                    } else {
                        None
                    };
                if let Some((folder, reason)) = pick {
                    out.push(FolderSuggestion {
                        message_id: m.id,
                        sender,
                        subject: if m.subject.is_empty() {
                            "(Kein Betreff)".into()
                        } else {
                            m.subject.clone()
                        },
                        date_label: format::list_date(m.date, now),
                        folder_key: format!("folder:{folder}"),
                        folder_name: name_of.get(&folder).cloned().unwrap_or_default(),
                        reason,
                    });
                }
            }
        }
        Ok(out)
    }

    /// Führt bestätigte Vorschläge aus. Lässt sich wie jedes Verschieben zurücknehmen.
    pub fn apply_moves(&self, moves: Vec<FolderMove>) -> Result<MoveOutcome> {
        let mut by_folder: Vec<(String, Vec<i64>)> = vec![];
        for m in moves {
            match by_folder.iter_mut().find(|(k, _)| *k == m.folder_key) {
                Some((_, ids)) => ids.push(m.message_id),
                None => by_folder.push((m.folder_key, vec![m.message_id])),
            }
        }
        let mut ids = vec![];
        let mut folders = 0;
        let mut last = String::new();
        for (key, group) in by_folder {
            let out = self.move_messages(group, key)?;
            if !out.ids.is_empty() {
                folders += 1;
                last = out.message;
            }
            ids.extend(out.ids);
        }
        let message = match (ids.len(), folders) {
            (0, _) => "Nichts zu verschieben".to_string(),
            (_, 1) => last,
            (n, f) => format!("{n} Mails in {f} Ordner einsortiert"),
        };
        Ok(MoveOutcome {
            ids,
            message,
            undo_seconds: imap_sync::UNDO_SECONDS as u32,
        })
    }

    // ---------- Schreiben ----------

    /// Leerer Entwurf. `account_id` 0 nimmt das erste Konto.
    pub fn new_draft(&self, account_id: i64) -> Result<Draft> {
        let signature = self.settings().signature;
        let s = self.store();
        let id = if account_id != 0 {
            s.account(account_id)?.id
        } else {
            let accounts = s.accounts()?;
            // Ein echtes Konto geht vor dem Demo-Postfach.
            accounts
                .iter()
                .find(|a| a.kind == AccountKind::Imap)
                .or(accounts.first())
                .map(|a| a.id)
                .ok_or_else(|| {
                    Mail42Error::InvalidInput("Es ist noch kein Konto eingerichtet.".into())
                })?
        };
        let signature = signature::for_account(&s, id, &signature);
        Ok(compose::new_draft(id, &signature))
    }

    // ---------- Entwürfe ----------

    /// Liegt diese Nachricht im Ordner „Entwürfe“? Dann öffnet ein Doppelklick sie zum Weiterschreiben.
    pub fn is_draft(&self, message_id: i64) -> bool {
        let s = self.store();
        s.message(message_id)
            .and_then(|m| s.folder(m.folder_id))
            .map(|f| {
                // Auch Entwurfsordner ohne Kennzeichen vom Server (nur am Namen erkennbar) zählen.
                let n = f.name.to_lowercase();
                f.role == FolderRole::Drafts || n.contains("entwürfe") || n.contains("entwurf") || n.contains("draft")
            })
            .unwrap_or(false)
    }

    /// Speichert den Entwurf im Ordner „Entwürfe“ des Kontos (auf dem Server, damit er überall da ist).
    /// Eine frühere Fassung wird ersetzt. Liefert den Entwurf mit seiner neuen Nummer zurück.
    pub fn save_draft(&self, draft: Draft) -> Result<Draft> {
        let mut draft = draft;
        let account = self.store().account(draft.account_id)?;
        // Kai 09.12.2026: nie mehrere Entwürfe derselben Mail. Antwort oder Weiterleitung, zu der schon
        // ein Entwurf liegt, ersetzt diesen; unveränderter Entwurf wird nicht neu gespeichert.
        {
            let s = self.store();
            if draft.draft_id == 0 && draft.original_id != 0 && draft.kind != DraftKind::Edit {
                if let Some(id) = draft_for(&s, &draft) {
                    draft.draft_id = id;
                }
            }
            if draft.draft_id != 0 {
                if let Some(old) = drafts::recall(&s, &s.message_id_header(draft.draft_id), account.id) {
                    let same = old.to.trim() == draft.to.trim()
                        && old.cc.trim() == draft.cc.trim()
                        && old.bcc.trim() == draft.bcc.trim()
                        && old.subject.trim() == draft.subject.trim()
                        && old.body.trim_end() == draft.body.trim_end()
                        && old.attachments.len() == draft.attachments.len();
                    if same && s.message(draft.draft_id).is_ok() {
                        return Ok(draft);
                    }
                }
            }
        }
        // Die Ursprungsmail kann inzwischen weg sein (gelöscht, verschoben, neu abgeglichen). Eine Antwort
        // darf daran nicht hängen bleiben: Sie geht dann ohne die Verweise auf das Original raus. Nur wenn
        // Anhänge aus dem Original mitgehen sollen, ist es wirklich nötig.
        let original = if draft.original_id != 0 {
            match self.loaded(draft.original_id) {
                Ok(o) => Some(o),
                Err(_) if draft.attachments.iter().all(|a| a.original_index < 0) => None,
                Err(e) => return Err(e),
            }
        } else {
            None
        };
        let built = compose::build(
            &account,
            &draft,
            original.as_ref().map(|o| o.2.as_slice()),
            true,
        )?;
        let bytes = built.message.formatted();
        let header = built
            .message
            .headers()
            .get_raw("Message-ID")
            .unwrap_or_default()
            .to_string();
        let old = if draft.draft_id != 0 {
            self.store().message(draft.draft_id).ok()
        } else {
            None
        };

        let new_id = if account.kind != AccountKind::Imap {
            // Demo-Postfach: der Entwurf liegt nur auf diesem Computer.
            let s = self.store();
            let folder = s
                .folders(account.id)?
                .into_iter()
                .find(|f| f.role == FolderRole::Drafts)
                .ok_or_else(|| Mail42Error::NotFound("Ordner „Entwürfe“".into()))?;
            let parsed = mime::summarize(&bytes, chrono::Utc::now().timestamp());
            s.insert_message(
                account.id,
                folder.id,
                &crate::store::NewMessage {
                    uid: s.next_local_uid(folder.id)?,
                    parsed: &parsed,
                    seen: true,
                    flagged: false,
                    answered: false,
                    keywords: &[],
                    raw: Some(&bytes),
                },
            )?;
            s.find_by_message_id(folder.id, &header)?
        } else {
            // Ein laufender Abgleich wird abgewartet, damit der Ordner danach sicher stimmt.
            let _guard = self.sync_lock.lock().unwrap();
            let folder =
                imap_sync::store_draft(&self.store, &account, &bytes, old.as_ref().map(|o| o.uid))?;
            self.store().find_by_message_id(folder, &header)?
        };
        let new_id = new_id.ok_or_else(|| {
            Mail42Error::NotFound(
                "Der Entwurf wurde gespeichert, ist aber im Ordner noch nicht zu sehen.".into(),
            )
        })?;

        let s = self.store();
        if let Some(o) = &old {
            drafts::forget(&s, &s.message_id_header(o.id));
            if o.id != new_id {
                let _ = s.delete_messages(&[o.id]);
            }
        }
        let mut saved = draft;
        // War der Entwurf eine wieder geöffnete Fassung, hängen seine Anhänge jetzt an der neuen.
        if saved.kind == DraftKind::Edit {
            saved.original_id = new_id;
        }
        saved.draft_id = 0;
        drafts::remember(&s, &header, &saved)?;
        saved.draft_id = new_id;
        Ok(saved)
    }

    /// Öffnet einen gespeicherten Entwurf zum Weiterschreiben.
    pub fn edit_draft(&self, message_id: i64) -> Result<Draft> {
        if !self.is_draft(message_id) {
            return Err(Mail42Error::InvalidInput(
                "Diese Nachricht ist kein Entwurf.".into(),
            ));
        }
        let (row, account, raw) = self.loaded(message_id)?;
        let s = self.store();
        if let Some(mut d) = drafts::recall(&s, &s.message_id_header(row.id), account.id) {
            // Antwort oder Weiterleitung: nur, wenn die Ursprungsmail noch da ist.
            let original_there =
                d.original_id == 0 || d.kind == DraftKind::Edit || s.message(d.original_id).is_ok();
            // Ein gemerkter Stand ohne Inhalt, obwohl die Mail Text hat, ist veraltet: dann die Mail selbst nehmen.
            let empty = d.to.trim().is_empty() && d.subject.trim().is_empty() && d.body.trim().is_empty();
            if original_there && !empty {
                if d.kind == DraftKind::Edit {
                    d.original_id = message_id;
                }
                d.draft_id = message_id;
                return Ok(d);
            }
        }
        compose::draft_from_message(account.id, message_id, &raw)
    }

    /// Signatur eines Kontos mit den Antworten des Assistenten. Beim ersten Mal sind Name,
    /// Mailadresse und, wenn erkennbar, die Webseite der Firma schon eingetragen.
    pub fn account_signature(&self, account_id: i64) -> Result<AccountSignature> {
        let general = self.settings().signature;
        let s = self.store();
        let account = s.account(account_id)?;
        let answers =
            signature::saved_answers(&s, account_id).unwrap_or_else(|| SignatureAnswers {
                greeting: "Mit freundlichen Grüßen".into(),
                name: account.name.clone(),
                role: String::new(),
                company: String::new(),
                address: String::new(),
                phone: String::new(),
                mobile: String::new(),
                email: account.email.clone(),
                website: company_domain(&account.email)
                    .map(|d| format!("www.{d}"))
                    .unwrap_or_default(),
                legal: String::new(),
            });
        let own = signature::saved_text(&s, account_id);
        Ok(AccountSignature {
            answers,
            own: own.is_some(),
            text: own.unwrap_or(general),
        })
    }

    /// Aus den Antworten die Signatur bauen (feste Vorlage, ohne KI). Speichert nichts.
    pub fn build_signature(&self, answers: SignatureAnswers) -> String {
        signature::build(&answers)
    }

    /// Signatur und Antworten für dieses Konto speichern.
    pub fn save_account_signature(
        &self,
        account_id: i64,
        answers: SignatureAnswers,
        text: String,
    ) -> Result<()> {
        let s = self.store();
        s.account(account_id)?;
        signature::save(&s, account_id, &answers, &text)
    }

    /// Antwort vorbereiten: Empfänger, Betreff mit „AW:“, Signatur. Der Verlauf wird beim Senden angehängt.
    pub fn reply_draft(&self, message_id: i64, all: bool) -> Result<Draft> {
        self.derived(
            message_id,
            if all {
                DraftKind::ReplyAll
            } else {
                DraftKind::Reply
            },
        )
    }

    /// Weiterleiten vorbereiten: Betreff mit „WG:“, Anhänge der Mail sind schon dabei.
    pub fn forward_draft(&self, message_id: i64) -> Result<Draft> {
        self.derived(message_id, DraftKind::Forward)
    }

    /// Mehrere Mails auf einmal weiterleiten (Kai 21.12.2026): eine neue Mail, an der jede markierte Mail
    /// als .eml-Datei hängt (wie Outlook und Thunderbird). Betreff „WG: <erster Betreff> (+N)“.
    /// Die Dateien liegen im Datenordner unter „weiterleiten“ und werden beim nächsten Aufruf ersetzt.
    pub fn forward_many(&self, message_ids: Vec<i64>) -> Result<Draft> {
        if message_ids.is_empty() {
            return Err(Mail42Error::InvalidInput("Keine Mail markiert.".into()));
        }
        if message_ids.len() == 1 {
            return self.forward_draft(message_ids[0]);
        }
        let dir = self.data_dir.join("weiterleiten");
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).map_err(|e| Mail42Error::Storage(format!("{}: {e}", dir.display())))?;
        let mut first: Option<crate::store::MsgRow> = None;
        let mut attachments = Vec::new();
        for (n, id) in message_ids.iter().enumerate() {
            let (row, _account, raw) = self.loaded(*id)?;
            let clean: String = row
                .subject
                .chars()
                .map(|c| if c.is_alphanumeric() || c == ' ' || c == '-' || c == '_' { c } else { ' ' })
                .collect::<String>()
                .split_whitespace()
                .collect::<Vec<_>>()
                .join(" ");
            let base: String = if clean.is_empty() { "Mail".into() } else { clean.chars().take(60).collect() };
            let name = format!("{base}.eml");
            // Eigener Unterordner je Mail, damit gleiche Betreffe sich nicht überschreiben.
            let sub = dir.join(n.to_string());
            std::fs::create_dir_all(&sub).map_err(|e| Mail42Error::Storage(format!("{}: {e}", sub.display())))?;
            let path = sub.join(&name);
            std::fs::write(&path, &raw).map_err(|e| Mail42Error::Storage(format!("{}: {e}", path.display())))?;
            attachments.push(DraftAttachment {
                name,
                path: path.to_string_lossy().into_owned(),
                original_index: -1,
                size_label: crate::format::size(raw.len() as u64),
            });
            if first.is_none() {
                first = Some(row);
            }
        }
        let first = first.expect("mindestens eine Mail");
        let mut d = self.new_draft(first.account_id)?;
        let rest = message_ids.len() - 1;
        let subject = first.subject.trim();
        d.subject = if subject.is_empty() {
            format!("WG: {} Mails", message_ids.len())
        } else {
            format!("WG: {subject} (+{rest})")
        };
        d.attachments = attachments;
        Ok(d)
    }

    /// Adressen, die zur Eingabe passen (aus dem bisherigen Mailverkehr).
    pub fn suggest_contacts(&self, query: String) -> Vec<String> {
        let s = self.store();
        // Zuerst das Adressbuch, dann Leute aus dem bisherigen Mailverkehr.
        let mut out = crate::contacts::suggest(&s, &query, SUGGESTIONS).unwrap_or_default();
        let address = |entry: &str| {
            entry
                .rsplit('<')
                .next()
                .unwrap_or("")
                .trim_end_matches('>')
                .to_lowercase()
        };
        for extra in s.contacts(&query, SUGGESTIONS).unwrap_or_default() {
            if !out.iter().any(|have| address(have) == address(&extra)) {
                out.push(extra);
            }
        }
        out.truncate(SUGGESTIONS);
        out
    }

    /// Verschickt den Entwurf. Die Kopie landet in „Gesendet“, die Ursprungsmail gilt als beantwortet.
    pub fn send(&self, draft: Draft) -> Result<SendOutcome> {
        let account = self.store().account(draft.account_id)?;
        // Die Ursprungsmail kann inzwischen weg sein (gelöscht, verschoben, neu abgeglichen). Eine Antwort
        // darf daran nicht hängen bleiben: Sie geht dann ohne die Verweise auf das Original raus. Nur wenn
        // Anhänge aus dem Original mitgehen sollen, ist es wirklich nötig.
        let original = if draft.original_id != 0 {
            match self.loaded(draft.original_id) {
                Ok(o) => Some(o),
                Err(_) if draft.attachments.iter().all(|a| a.original_index < 0) => None,
                Err(e) => return Err(e),
            }
        } else {
            None
        };
        let built = compose::build(
            &account,
            &draft,
            original.as_ref().map(|o| o.2.as_slice()),
            false,
        )?;
        let bytes = built.message.formatted();
        let replied = matches!(draft.kind, DraftKind::Reply | DraftKind::ReplyAll);
        // Der gespeicherte Entwurf, der mit dem Senden verschwinden soll.
        let saved = if draft.draft_id != 0 {
            let s = self.store();
            match (s.message(draft.draft_id), s.folder_path_of(draft.draft_id)) {
                (Ok(row), Ok(path)) => Some((row, path)),
                _ => None,
            }
        } else {
            None
        };

        if account.kind != AccountKind::Imap {
            // Demo-Postfach: nichts verlässt den Computer, die Mail liegt nur in „Gesendet“.
            let s = self.store();
            if let Some(sent) = s
                .folders(account.id)?
                .into_iter()
                .find(|f| f.role == FolderRole::Sent)
            {
                let parsed = mime::summarize(&bytes, chrono::Utc::now().timestamp());
                s.insert_message(
                    account.id,
                    sent.id,
                    &crate::store::NewMessage {
                        uid: s.next_local_uid(sent.id)?,
                        parsed: &parsed,
                        seen: true,
                        flagged: false,
                        answered: false,
                        keywords: &[],
                        raw: Some(&bytes),
                    },
                )?;
            }
            if replied {
                s.set_answered(draft.original_id)?;
            }
            if let Some((row, _)) = &saved {
                drafts::forget(&s, &s.message_id_header(row.id));
                s.delete_messages(&[row.id])?;
            }
            return Ok(SendOutcome {
                message: "In „Gesendet“ abgelegt".into(),
                warning: "Das Demo-Postfach verschickt nichts wirklich.".into(),
            });
        }

        let credential = {
            let scope = self.store().scope();
            oauth::credential(&self.store, &scope, account.id, &oauth::endpoints)?
        };
        self.send_over_smtp(&account, &credential, &built.message)?;

        // Ab hier ist die Mail draußen. Was jetzt noch schiefgeht, ist nur ein Hinweis.
        if replied {
            let _ = self.store().set_answered(draft.original_id);
        }
        if let Some((row, path)) = &saved {
            // Der Entwurf ist verschickt und verschwindet aus „Entwürfe“.
            let _ = imap_sync::remove_draft(&self.store, &account, path, row.uid);
            let s = self.store();
            drafts::forget(&s, &s.message_id_header(row.id));
            let _ = s.delete_messages(&[row.id]);
        }
        let origin = match &original {
            Some(_) if draft.kind == DraftKind::Edit => None,
            Some((row, _, _)) => self
                .store()
                .folder_path_of(row.id)
                .ok()
                .map(|path| (path, row.uid, draft.kind == DraftKind::Forward)),
            None => None,
        };
        // Läuft gerade ein Abgleich, holt der die Kopie ohnehin ab.
        let free = self.sync_lock.try_lock();
        let warning =
            match imap_sync::file_sent(&self.store, &account, &bytes, origin, free.is_ok()) {
                Ok(()) => String::new(),
                Err(e) => format!(
                    "Die Mail ist raus, aber die Kopie für „Gesendet“ ließ sich nicht ablegen: {e}"
                ),
            };
        Ok(SendOutcome {
            message: compose::sent_message(&built.recipients),
            warning,
        })
    }

    // ---------- Zustand der Oberfläche ----------

    /// Kleiner Merkzettel für die Oberfläche (z. B. Spaltenbreite, aufgeklappte Ordner).
    /// Leer, wenn noch nichts gespeichert ist.
    pub fn ui_state(&self, key: String) -> String {
        self.reader()
            .setting(&format!("ui.{key}"))
            .unwrap_or_default()
    }

    pub fn set_ui_state(&self, key: String, value: String) -> Result<()> {
        self.store().set_setting(&format!("ui.{key}"), &value)
    }

    // ---------- Filter-Chips über der Mailliste ----------

    /// Alle Chips in ihrer Reihenfolge, auch ausgeblendete. „Alle“ gehört nicht dazu.
    pub fn list_chips(&self) -> Vec<ListChip> {
        crate::chips::load(&self.store())
    }

    /// Speichert Reihenfolge, Sichtbarkeit und Regeln. Danach die Liste neu laden.
    pub fn save_chips(&self, chips: Vec<ListChip>) -> Result<()> {
        crate::chips::save(&self.store(), &chips)
    }

    /// Legt einen eigenen Chip an (sichtbar, ans Ende) und gibt ihn zurück.
    pub fn add_chip(
        &self,
        name: String,
        senders: Vec<String>,
        keywords: Vec<String>,
    ) -> Result<ListChip> {
        if name.trim().is_empty() {
            return Err(Mail42Error::InvalidInput(
                "Der Filter braucht einen Namen".into(),
            ));
        }
        let s = self.store();
        let mut chips = crate::chips::load(&s);
        let chip = ListChip {
            id: crate::chips::new_id(&chips),
            name,
            builtin: false,
            visible: true,
            senders,
            keywords,
            excluded: vec![],
        };
        chips.push(chip.clone());
        crate::chips::save(&s, &chips)?;
        Ok(crate::chips::load(&s)
            .into_iter()
            .find(|c| c.id == chip.id)
            .unwrap_or(chip))
    }

    /// Absender dieser Mail in einen Chip aufnehmen (`include`) oder dort nie mehr zeigen.
    /// Gemerkt wird die Domain (amazon.de), bei Gmail, GMX und Co. die Adresse.
    /// Gibt zurück, was gemerkt wurde.
    pub fn chip_sender(
        &self,
        chip_id: String,
        sender_email: String,
        include: bool,
    ) -> Result<String> {
        let key = crate::chips::sender_key(&sender_email);
        if key.is_empty() {
            return Err(Mail42Error::InvalidInput("Kein Absender".into()));
        }
        let s = self.store();
        let mut chips = crate::chips::load(&s);
        let Some(chip) = chips.iter_mut().find(|c| c.id == chip_id) else {
            return Err(Mail42Error::InvalidInput(
                "Diesen Filter gibt es nicht".into(),
            ));
        };
        let (add, remove) = if include {
            (&mut chip.senders, &mut chip.excluded)
        } else {
            (&mut chip.excluded, &mut chip.senders)
        };
        remove.retain(|r| {
            r != &key && !(key.contains('@') && r == key.rsplit('@').next().unwrap_or(""))
        });
        if !add.contains(&key) {
            add.push(key.clone());
        }
        crate::chips::save(&s, &chips)?;
        Ok(key)
    }

    // ---------- Firmenlogos der Absender (BIMI) ----------

    /// Firmenlogos zu diesen Mails, nur wenn in den Pro-Einstellungen eingeschaltet (UiState
    /// `sender_logos` = "1") und nur für Mails, die der Empfangsserver als echt bestätigt hat. Holt fehlende
    /// Logos aus dem Netz (dauert dann ein paar Sekunden): darum im Hintergrund aufrufen.
    pub fn sender_logos(&self, message_ids: Vec<i64>) -> Vec<SenderLogo> {
        if self.ui_state("sender_logos".into()) != "1" {
            return vec![];
        }
        // 1. Welche Mail kommt von welcher bestätigten Domain?
        let mut by_message: Vec<(i64, String)> = vec![];
        for id in message_ids {
            let known = self.logo_domains.lock().unwrap().get(&id).cloned();
            let domain = match known {
                Some(d) => d,
                None => {
                    let raw = self.store().raw(id).ok().flatten();
                    let d = raw.and_then(|r| crate::bimi::verified_domain(&r));
                    self.logo_domains.lock().unwrap().insert(id, d.clone());
                    d
                }
            };
            if let Some(d) = domain {
                by_message.push((id, d));
            }
        }
        // 2. Logo je Domain: aus dem Zwischenspeicher oder neu holen (höchstens 30 auf einmal, je 6 gleichzeitig).
        let now = chrono::Utc::now().timestamp();
        let mut domains: Vec<String> = by_message.iter().map(|(_, d)| d.clone()).collect();
        domains.sort();
        domains.dedup();
        let mut paths: std::collections::HashMap<String, String> = Default::default();
        let mut missing = vec![];
        for d in domains {
            let saved = self
                .store()
                .setting(&format!("bimi:{d}"))
                .unwrap_or_default();
            if let Some(at) = saved.strip_prefix("-|") {
                if now - at.parse::<i64>().unwrap_or(0) < crate::bimi::RETRY_SECONDS {
                    continue;
                }
            } else if !saved.is_empty() && std::path::Path::new(&saved).exists() {
                paths.insert(d, saved);
                continue;
            }
            missing.push(d);
        }
        let dir = self.data_dir.join("logos");
        for group in missing.iter().take(30).collect::<Vec<_>>().chunks(6) {
            let found: Vec<(String, Result<Option<String>>)> = std::thread::scope(|scope| {
                let jobs: Vec<_> = group
                    .iter()
                    .map(|d| {
                        let dir = &dir;
                        scope.spawn(move || ((*d).clone(), crate::bimi::fetch_logo(dir, d)))
                    })
                    .collect();
                jobs.into_iter().filter_map(|j| j.join().ok()).collect()
            });
            for (d, result) in found {
                match result {
                    Ok(Some(path)) => {
                        let _ = self.store().set_setting(&format!("bimi:{d}"), &path);
                        paths.insert(d, path);
                    }
                    Ok(None) => {
                        let _ = self
                            .store()
                            .set_setting(&format!("bimi:{d}"), &format!("-|{now}"));
                    }
                    // Netzfehler: beim nächsten Mal noch einmal versuchen.
                    Err(_) => {}
                }
            }
        }
        by_message
            .into_iter()
            .filter_map(|(id, d)| {
                paths.get(&d).map(|p| SenderLogo {
                    message_id: id,
                    path: p.clone(),
                })
            })
            .collect()
    }

    // ---------- Homescreen ----------

    pub fn home(&self, dark: bool) -> Result<HomeScreen> {
        let _ = dark; // Farben kommen aus dem Design, nicht mehr aus der Startseite
        let settings = self.settings();
        home::build(&self.reader(), &settings)
    }

    /// Die Kacheln der Startseite neu anordnen: Reihenfolge und Größe wie übergeben.
    /// Was nicht in der Liste steht, verschwindet von der Seite und lässt sich wieder hinzufügen.
    pub fn set_home_layout(&self, items: Vec<HomeLayoutItem>) -> Result<()> {
        home::save_layout(&self.store(), &items)
    }

    /// Ein eigenes Bild oder Logo für eine Kachel der Startseite; ein leerer Pfad entfernt es.
    pub fn set_home_tile_image(&self, kind: String, path: String) -> Result<()> {
        home::set_image(&self.store(), &kind, &path)
    }

    /// Zurück zur ruhigen Standard-Startseite.
    pub fn reset_home_layout(&self) -> Result<()> {
        home::reset_layout(&self.store())
    }
}

/// Anzeigename eines Kontos: selbst gewählt, sonst der Anbieter aus der Adresse.

// ---------- Kalender und Kontakte ----------

#[uniffi::export]
impl MailEngine {
    /// Die Monatsansicht für diesen Monat (1 bis 12).
    pub fn calendar_month(&self, year: i32, month: u32) -> Result<CalendarMonth> {
        crate::calendar::month(&self.store(), year, month, Local::now().date_naive())
    }

    /// Die Monatsansicht für heute.
    pub fn calendar_today(&self) -> Result<CalendarMonth> {
        let today = Local::now().date_naive();
        use chrono::Datelike as _;
        crate::calendar::month(&self.store(), today.year(), today.month(), today)
    }

    /// Die Wochen- oder Tagesansicht mit Stundenraster. `start` ist ein Zeitpunkt am gewünschten Tag
    /// (0 = heute). `days` = 1 zeigt genau diesen Tag, 5 die Arbeitswoche und 7 die ganze Woche ab Montag.
    pub fn calendar_week(&self, start: i64, days: u32) -> Result<CalendarWeek> {
        let now = Local::now().naive_local();
        let day = if start > 0 {
            crate::calendar::local_day(start)
        } else {
            now.date()
        };
        crate::calendar::week(&self.store(), day, days, now)
    }

    /// Die Auswahl „Erinnerung“ für einen Termin, der gerade `current` Minuten eingestellt hat.
    pub fn reminder_choices(&self, current: i32) -> Vec<ReminderChoice> {
        crate::calendar::reminder_choices(current)
    }

    /// Erinnerungen an Termine, die jetzt fällig sind. Die Oberfläche fragt das etwa jede halbe Minute ab,
    /// zeigt sie und meldet jede mit `reminder_done` als gesehen.
    pub fn due_reminders(&self) -> Result<Vec<Reminder>> {
        crate::calendar::due_reminders(&self.store(), Local::now().naive_local())
    }

    /// Zeitpunkt der nächsten Erinnerung (Unix-Sekunden), 0 = keine. Android stellt damit seinen Wecker,
    /// damit Erinnerungen auch bei geschlossener App kommen.
    pub fn next_reminder_at(&self) -> Result<i64> {
        crate::calendar::next_reminder_at(&self.store(), Local::now().naive_local())
    }

    /// Eine Erinnerung ist gesehen. `again_minutes` > 0: in so vielen Minuten noch einmal erinnern.
    pub fn reminder_done(&self, event_id: i64, start: i64, again_minutes: u32) -> Result<()> {
        crate::calendar::reminder_done(
            &self.store(),
            event_id,
            start,
            again_minutes,
            Local::now().timestamp(),
        )
    }

    /// Sucht Termine nach Titel, Ort, Notizen und Teilnehmern. Bevorstehendes zuerst, dann Vergangenes;
    /// eine Serie steht einmal da, mit ihrem nächsten Termin.
    pub fn search_events(&self, query: String, limit: u32) -> Result<Vec<CalendarEvent>> {
        crate::calendar::search(&self.store(), &query, limit, Local::now().naive_local())
    }

    /// Die nächsten `days` Tage, nur Tage mit Terminen.
    pub fn calendar_agenda(&self, days: u32) -> Result<Vec<AgendaDay>> {
        // Kai 08.12.2026: Was heute schon vorbei ist, steht nicht mehr unter „Als Nächstes“.
        let now = chrono::Utc::now().timestamp();
        let mut list = crate::calendar::agenda(&self.store(), days, Local::now().date_naive())?;
        for d in &mut list {
            d.events.retain(|e| e.all_day || e.end > now);
        }
        list.retain(|d| !d.events.is_empty());
        Ok(list)
    }

    pub fn calendars(&self) -> Result<Vec<CalendarInfo>> {
        crate::calendar::calendars(&self.store())
    }

    /// Blendet einen Kalender ein oder aus.
    pub fn set_calendar_visible(&self, calendar_id: i64, visible: bool) -> Result<()> {
        crate::calendar::set_visible(&self.store(), calendar_id, visible)
    }

    /// Ein leerer Termin ab `start` (Unix-Zeit; 0 = die nächste volle Stunde). Mitternacht eines Tages
    /// aus der Monatsansicht wird zu neun Uhr an diesem Tag.
    pub fn new_event(&self, start: i64) -> Result<EventDraft> {
        crate::calendar::new_draft(&self.store(), start, Local::now())
    }

    /// Ein bestehender Termin zum Bearbeiten. Bei Serien ist es immer die ganze Serie.
    pub fn edit_event(&self, event_id: i64) -> Result<EventDraft> {
        let s = self.store();
        crate::calendar::single_draft(
            &s,
            &crate::calendar::get(&s, event_id)?,
            &s.own_addresses()?,
        )
    }

    /// Nur dieser eine Termin einer Serie zum Bearbeiten: `start` ist sein Beginn, wie ihn die Ansicht
    /// zeigt. Beim Speichern ersetzt er dieses eine Vorkommen, die Serie bleibt.
    pub fn edit_occurrence(&self, event_id: i64, start: i64) -> Result<EventDraft> {
        let s = self.store();
        crate::calendar::occurrence_draft(&s, event_id, start, &s.own_addresses()?)
    }

    /// Die ganze Serie zum Bearbeiten, auch wenn `event_id` einer ihrer einzeln geänderten Termine ist.
    pub fn edit_series(&self, event_id: i64) -> Result<EventDraft> {
        let s = self.store();
        let st = crate::calendar::get(&s, event_id)?;
        let draft = crate::calendar::single_draft(&s, &st, &s.own_addresses()?)?;
        if draft.series_id > 0 {
            let master = crate::calendar::get(&s, draft.series_id)?;
            return crate::calendar::single_draft(&s, &master, &s.own_addresses()?);
        }
        Ok(draft)
    }

    /// Löscht nur diesen einen Termin einer Serie.
    pub fn delete_occurrence(&self, event_id: i64, start: i64) -> Result<()> {
        crate::calendar::delete_occurrence(&self.store(), event_id, start)
    }

    /// Speichert den Termin und gibt seine Nummer zurück. Einladungen gehen dabei nicht raus;
    /// dafür ist [`MailEngine::save_event_and_invite`] da.
    pub fn save_event(&self, draft: EventDraft) -> Result<i64> {
        let s = self.store();
        let me = Self::inviter(&s, "")?.map(|a| crate::calendar::Person {
            name: a.name.trim().to_string(),
            email: a.email.to_lowercase(),
            status: String::new(),
        });
        crate::calendar::save_as(&s, &draft, me.as_ref())
    }

    /// Verschiebt einen Termin auf einen neuen Beginn, die Dauer bleibt (Ziehen mit der Maus oder dem Finger).
    /// Bei einer Serie wandert nur der eine Termin, der bei `start` beginnt. Teilnehmer bekommen die Änderung.
    pub fn move_event(&self, event_id: i64, start: i64, new_start: i64) -> Result<SendOutcome> {
        let mut draft = self.edit_occurrence(event_id, start)?;
        if !draft.organizer.is_empty() {
            return Err(Mail42Error::InvalidInput(format!(
                "Diesen Termin hat {} angesetzt. Verschieben kann ihn nur, wer eingeladen hat.",
                draft.organizer
            )));
        }
        crate::calendar::shift_draft(&mut draft, new_start);
        self.save_event_and_invite(draft)
    }

    /// Speichert den Termin und schreibt den Teilnehmern: neue bekommen die Einladung, bei geänderter
    /// Zeit, geändertem Ort oder Titel alle die Aktualisierung, Ausgeladene eine Absage.
    /// Ohne Teilnehmer ist es dasselbe wie [`MailEngine::save_event`].
    pub fn save_event_and_invite(&self, draft: EventDraft) -> Result<SendOutcome> {
        use crate::calendar as cal;
        // Ein einzelner Termin einer Serie wird mit dem Vorkommen verglichen, das er ersetzt.
        let single = draft.series_id != 0;
        let before: Option<cal::Ev> = {
            let s = self.store();
            if draft.id != 0 {
                Some(cal::mail_shape(&cal::get(&s, draft.id)?))
            } else if draft.series_id > 0 {
                Some(cal::occurrence_ev(&s, draft.series_id, draft.occurrence)?)
            } else {
                None
            }
        };
        let id = self.save_event(draft)?;
        let (after, own) = {
            let s = self.store();
            (cal::mail_shape(&cal::get(&s, id)?), s.own_addresses()?)
        };
        let saved = |extra: &str| SendOutcome {
            message: format!("Gespeichert{extra}"),
            warning: String::new(),
        };
        let was: Vec<cal::Person> = before
            .as_ref()
            .filter(|b| cal::is_own(b, &own))
            .map(|b| b.attendees.clone())
            .unwrap_or_default();
        if !cal::is_own(&after, &own) || (after.attendees.is_empty() && was.is_empty()) {
            return Ok(saved(""));
        }
        let organizer = if after.organizer.email.is_empty() {
            before
                .as_ref()
                .map(|b| b.organizer.email.clone())
                .unwrap_or_default()
        } else {
            after.organizer.email.clone()
        };
        let Some(account) = Self::inviter(&self.store(), &organizer)? else {
            return Ok(SendOutcome {
                message: "Gespeichert".into(),
                warning: "Ohne Mailkonto gehen keine Einladungen raus.".into(),
            });
        };
        let changed = before.as_ref().is_none_or(|b| {
            (b.start, b.end, b.all_day) != (after.start, after.end, after.all_day)
                || b.title != after.title
                || b.location != after.location
                || b.notes != after.notes
                || b.rrule != after.rrule
        });
        let has = |list: &[cal::Person], p: &cal::Person| list.iter().any(|x| x.email == p.email);
        let fresh: Vec<cal::Person> = after
            .attendees
            .iter()
            .filter(|p| !has(&was, p))
            .cloned()
            .collect();
        let known: Vec<cal::Person> = after
            .attendees
            .iter()
            .filter(|p| has(&was, p))
            .cloned()
            .collect();
        let gone: Vec<cal::Person> = was
            .iter()
            .filter(|p| !has(&after.attendees, p))
            .cloned()
            .collect();
        let now = chrono::Utc::now().timestamp();
        let host = if account.name.trim().is_empty() {
            account.email.clone()
        } else {
            account.name.trim().to_string()
        };
        let mut sent = 0usize;
        let mut demo = false;
        let mut problems: Vec<String> = Vec::new();
        let mut post =
            |to: &[cal::Person], ev: &cal::Ev, method: &str, subject: String, opening: String| {
                if to.is_empty() {
                    return;
                }
                let pairs: Vec<(String, String)> = to
                    .iter()
                    .map(|p| (p.name.clone(), p.email.clone()))
                    .collect();
                let result = compose::calendar_mail(
                    &account,
                    &pairs,
                    &subject,
                    &cal::invitation_text(ev, &opening),
                    &cal::write_ics(ev, Some(method), now),
                    method,
                )
                .and_then(|m| self.deliver_calendar(&account, &m));
                match result {
                    Ok(real) => {
                        sent += to.len();
                        demo |= !real;
                    }
                    Err(e) => problems.push(e.to_string()),
                }
            };
        let request = after.clone();
        post(
            &fresh,
            &request,
            "REQUEST",
            format!("Einladung: {}", request.title),
            format!("{host} lädt ein:"),
        );
        if changed {
            post(
                &known,
                &request,
                "REQUEST",
                format!("Aktualisiert: {}", request.title),
                if single {
                    format!("{host} hat einen einzelnen Termin der Serie geändert:")
                } else {
                    format!("{host} hat den Termin geändert:")
                },
            );
        }
        if !gone.is_empty() {
            let mut cancel = request.clone();
            cancel.cancelled = true;
            cancel.attendees = gone.clone();
            if cancel.organizer.email.is_empty() {
                cancel.organizer = cal::Person {
                    name: account.name.trim().to_string(),
                    email: account.email.to_lowercase(),
                    status: String::new(),
                };
            }
            post(
                &gone,
                &cancel,
                "CANCEL",
                format!("Abgesagt: {}", cancel.title),
                format!("{host} hat dich von diesem Termin ausgeladen:"),
            );
        }
        let people = |n: usize| {
            if n == 1 {
                "1 Person".to_string()
            } else {
                format!("{n} Personen")
            }
        };
        let mut warning = problems.join(" ");
        if demo && warning.is_empty() {
            warning = "Das Demo-Postfach verschickt die Einladung nicht wirklich.".into();
        }
        Ok(SendOutcome {
            message: if sent > 0 {
                format!("Gespeichert, {} benachrichtigt", people(sent))
            } else {
                "Gespeichert".into()
            },
            warning,
        })
    }

    /// Löscht den Termin. Hat man selbst dazu eingeladen, bekommen die Teilnehmer eine Absage.
    pub fn delete_event_and_cancel(&self, event_id: i64) -> Result<SendOutcome> {
        use crate::calendar as cal;
        let gone = cal::mail_shape(&cal::get(&self.store(), event_id)?);
        cal::delete(&self.store(), event_id)?;
        self.send_cancellation(gone)
    }

    /// Die Tage eines Termins zum Auswählen beim Löschen: jedes Vorkommen einer Serie, jeder Tag eines
    /// ganztägigen Termins über mehrere Tage. Ein gewöhnlicher Termin gibt nur sich selbst zurück.
    pub fn series_days(&self, event_id: i64) -> Result<Vec<CalendarEvent>> {
        crate::calendar::series_days(&self.store(), event_id, Local::now().date_naive())
    }

    /// Löscht nur die gewählten Tage (je `id` und `start` aus [`MailEngine::series_days`]); der Rest bleibt.
    /// Sind alle gewählt, verschwindet der ganze Termin. Teilnehmer bekommen jeweils die Absage.
    pub fn delete_series_days(&self, event_id: i64, picked: Vec<CalendarEvent>) -> Result<SendOutcome> {
        use crate::calendar as cal;
        let all = self.series_days(event_id)?;
        let chosen: Vec<&CalendarEvent> = all
            .iter()
            .filter(|d| picked.iter().any(|p| p.id == d.id && p.start == d.start))
            .collect();
        if chosen.is_empty() {
            return Err(Mail42Error::InvalidInput("Kein Tag gewählt.".into()));
        }
        let master = cal::root_id(&self.store(), event_id)?;
        let series = {
            let s = self.store();
            !cal::get(&s, master)?.ev.rrule.is_empty()
        };
        if chosen.len() == all.len() || all.len() <= 1 {
            return self.delete_event_and_cancel(master);
        }
        if !series {
            // Mehrtägiger ganztägiger Termin: kürzen oder in Stücke teilen.
            let drafts = {
                let s = self.store();
                let starts: Vec<i64> = chosen.iter().map(|d| d.start).collect();
                cal::drop_days(&s, master, &starts, &s.own_addresses()?)?
            };
            let mut last = None;
            for d in drafts {
                last = Some(self.save_event_and_invite(d)?);
            }
            return Ok(last.map(|mut o| {
                o.message = gone_label(chosen.len());
                o
            }).unwrap_or(SendOutcome { message: gone_label(chosen.len()), warning: String::new() }));
        }
        let mut warnings = vec![];
        for d in &chosen {
            let o = self.delete_occurrence_and_cancel(d.id, d.start)?;
            if !o.warning.is_empty() && !warnings.contains(&o.warning) {
                warnings.push(o.warning);
            }
        }
        Ok(SendOutcome { message: gone_label(chosen.len()), warning: warnings.join(" ") })
    }

    /// Löscht einen einzelnen Termin einer Serie; die Serie selbst bleibt. Hat man selbst dazu eingeladen,
    /// bekommen die Teilnehmer eine Absage nur für diesen einen Termin.
    /// `event_id` ist die Serie (oder ein schon einzeln geänderter Termin), `start` der Beginn des Termins.
    pub fn delete_occurrence_and_cancel(&self, event_id: i64, start: i64) -> Result<SendOutcome> {
        use crate::calendar as cal;
        let gone = {
            let s = self.store();
            let st = cal::get(&s, event_id)?;
            if !st.override_of.is_empty() || st.ev.rrule.is_empty() {
                cal::mail_shape(&st)
            } else {
                let at =
                    cal::occurrence_draft(&s, event_id, start, &s.own_addresses()?)?.occurrence;
                cal::occurrence_ev(&s, event_id, at)?
            }
        };
        cal::delete_occurrence(&self.store(), event_id, start)?;
        self.send_cancellation(gone)
    }
}

fn gone_label(n: usize) -> String {
    if n == 1 { "1 Termin gelöscht".into() } else { format!("{n} Termine gelöscht") }
}

impl MailEngine {
    /// Sagt einen schon gelöschten Termin bei seinen Teilnehmern ab, wenn man selbst dazu eingeladen hat.
    fn send_cancellation(&self, gone: crate::calendar::Ev) -> Result<SendOutcome> {
        use crate::calendar as cal;
        let own = self.store().own_addresses()?;
        let deleted = SendOutcome {
            message: "Gelöscht".into(),
            warning: String::new(),
        };
        if gone.attendees.is_empty() || gone.organizer.email.is_empty() || !cal::is_own(&gone, &own)
        {
            return Ok(deleted);
        }
        let Some(account) = Self::inviter(&self.store(), &gone.organizer.email)? else {
            return Ok(deleted);
        };
        let mut cancel = gone;
        cancel.cancelled = true;
        cancel.sequence += 1;
        let host = if account.name.trim().is_empty() {
            account.email.clone()
        } else {
            account.name.trim().to_string()
        };
        let pairs: Vec<(String, String)> = cancel
            .attendees
            .iter()
            .map(|p| (p.name.clone(), p.email.clone()))
            .collect();
        let now = chrono::Utc::now().timestamp();
        let result = compose::calendar_mail(
            &account,
            &pairs,
            &format!("Abgesagt: {}", cancel.title),
            &cal::invitation_text(&cancel, &format!("{host} hat diesen Termin abgesagt:")),
            &cal::write_ics(&cancel, Some("CANCEL"), now),
            "CANCEL",
        )
        .and_then(|m| self.deliver_calendar(&account, &m));
        let n = pairs.len();
        let people = if n == 1 {
            "1 Person".to_string()
        } else {
            format!("{n} Personen")
        };
        Ok(match result {
            Ok(real) => SendOutcome {
                message: format!("Gelöscht, Absage an {people} gesendet"),
                warning: if real {
                    String::new()
                } else {
                    "Das Demo-Postfach verschickt die Absage nicht wirklich.".into()
                },
            },
            Err(e) => SendOutcome {
                message: "Gelöscht".into(),
                warning: format!("Die Absage ging nicht raus: {e}"),
            },
        })
    }
}

#[uniffi::export]
impl MailEngine {
    /// Löscht den Termin (bei Serien die ganze Serie).
    pub fn delete_event(&self, event_id: i64) -> Result<()> {
        crate::calendar::delete(&self.store(), event_id)
    }

    /// Trägt den Termin, nach dem die Mail fragt, so in den Kalender ein, wie Mail42 ihn erkannt hat.
    /// Gibt die Frage in ihrem neuen Zustand zurück („Im Kalender eingetragen“).
    pub fn enter_event_hint(&self, message_id: i64) -> Result<EventHint> {
        self.enter_event_hint_in(message_id, 0)
    }

    /// Kalender, die die Terminfrage zur Wahl stellt (sichtbar, beschreibbar, Standard zuerst). Bei mehr als
    /// einem fragt die App bei „Ja, eintragen“, wohin (Kai, 12.12.2026).
    pub fn event_target_calendars(&self) -> Result<Vec<CalendarInfo>> {
        crate::calendar::writable_calendars(&self.store())
    }

    /// Baut den Volltext-Suchindex in kleinen Schritten auf (die App ruft das im Hintergrund in einer Schleife,
    /// bis `done`): höchstens `limit` Mails pro Aufruf, neueste zuerst. Danach reicht ein Aufruf nach jedem Abgleich.
    pub fn search_index_step(&self, limit: u32) -> Result<SearchIndexState> {
        let worked = self.fts_step(limit.clamp(1, 2000))?;
        let (indexed, total) = self.reader().fts_state()?;
        Ok(SearchIndexState { indexed, total, done: worked == 0 })
    }

    /// Lädt im Hintergrund die Inhalte älterer Mails der letzten 12 Monate (vom Abgleich kommt bei ihnen nur der
    /// Kopf), damit sich jede Mail sofort öffnet und die Suche ihren Text findet (Tempo, Kai 14.12.2026). Je
    /// Aufruf höchstens `max` Mails je Konto, neueste zuerst. Die App ruft das nach dem Abgleich in einer Schleife,
    /// bis 0 kommt; auf dem Handy nur im WLAN. Fehler eines Kontos halten die anderen nicht auf.
    pub fn prefetch_bodies(&self, max: u32) -> u32 {
        let since = Local::now().timestamp() - 365 * 86_400;
        let accounts: Vec<_> = match self.store().accounts() {
            Ok(a) => a.into_iter().filter(|a| a.kind == AccountKind::Imap).collect(),
            Err(_) => return 0,
        };
        let max = max.clamp(1, 500);
        let mut done = 0;
        for a in &accounts {
            if let Ok(n) = imap_sync::prefetch_bodies(&self.store, a, since, max) {
                done += n;
            }
        }
        done
    }

    /// Sucht die Wörter auch auf den Mailservern, in Ordnern mit Mails, deren Text Mail42 nicht gespeichert
    /// hat (ältere Mails), lädt bis zu 60 Treffer nach und nimmt sie in den Suchindex auf. Danach findet die
    /// normale Suche sie. Liefert, wie viele Mails neu dazukamen. Fehler eines Kontos halten die anderen nicht auf.
    pub fn search_server(&self, text: String) -> Result<u32> {
        let query = crate::search::parse(&text, Local::now());
        let words: Vec<String> = query
            .text
            .split(|c: char| !c.is_alphanumeric())
            .filter(|w| w.chars().count() >= 2)
            .map(str::to_string)
            .collect();
        if words.is_empty() {
            return Ok(0);
        }
        let work: Vec<(crate::store::AccountRow, Vec<(i64, String)>)> = {
            let s = self.store();
            let mut out = vec![];
            for a in s.accounts()? {
                if a.kind != AccountKind::Imap {
                    continue;
                }
                let mut st = s.conn.prepare(
                    "SELECT DISTINCT f.id, f.path FROM messages m JOIN folders f ON f.id=m.folder_id
                     LEFT JOIN bodies b ON b.message_id=m.id
                     WHERE m.account_id=?1 AND b.message_id IS NULL AND m.expunge=0 AND f.role NOT IN ('trash','junk')",
                )?;
                let folders: Vec<(i64, String)> = st
                    .query_map([a.id], |r| Ok((r.get(0)?, r.get(1)?)))?
                    .collect::<rusqlite::Result<_>>()?;
                if !folders.is_empty() {
                    out.push((a, folders));
                }
            }
            out
        };
        let mut loaded = 0;
        for (account, folders) in &work {
            match crate::imap_sync::server_search(&self.store, account, folders, &words, 60usize.saturating_sub(loaded as usize)) {
                Ok(n) => loaded += n,
                Err(_) => continue,
            }
        }
        if loaded > 0 {
            self.store().fts_step(loaded + 10)?;
        }
        Ok(loaded)
    }

    /// Wie weit der Suchindex ist, ohne etwas zu tun.
    pub fn search_index_state(&self) -> Result<SearchIndexState> {
        let (indexed, total) = self.reader().fts_state()?;
        Ok(SearchIndexState { indexed, total, done: indexed >= total })
    }

    /// Wie `enter_event_hint`, aber in diesen Kalender (0 = Standardkalender).
    pub fn enter_event_hint_in(&self, message_id: i64, calendar_id: i64) -> Result<EventHint> {
        let hint = self.message(message_id, false)?.event_hint.ok_or_else(|| {
            Mail42Error::NotFound("In dieser Mail steht kein Termin mehr zum Eintragen.".into())
        })?;
        if hint.entered {
            return Ok(hint);
        }
        let mut draft = hint.draft;
        if calendar_id != 0 {
            draft.calendar_id = calendar_id;
        }
        let event_id = self.save_event(draft)?;
        crate::calendar::set_hint_state(&self.store(), message_id, "entered", event_id)?;
        self.message(message_id, false)?
            .event_hint
            .ok_or_else(|| Mail42Error::NotFound("Der Termin wurde nicht gespeichert.".into()))
    }

    /// Die Frage zu dieser Mail nicht mehr zeigen: weil sie nicht passt, oder weil der Termin nach dem
    /// Anpassen von Hand gespeichert wurde.
    pub fn dismiss_event_hint(&self, message_id: i64) -> Result<()> {
        crate::calendar::set_hint_state(&self.store(), message_id, "dismissed", 0)
    }

    /// Speichert den vorgeschlagenen Kontakt aus dieser Mail im Adressbuch (Kai, 07.12.2026).
    /// `contact`: der Vorschlag, gegebenenfalls angepasst. Gibt die Frage im neuen Zustand zurück.
    pub fn save_contact_hint(&self, message_id: i64, contact: Contact) -> Result<ContactHint> {
        let mut contact = contact;
        contact.id = 0;
        let id = crate::contacts::save(&self.store(), &contact)?;
        self.store()
            .set_setting(&format!("contact_hint.{message_id}"), &format!("saved:{id}"))?;
        let c = crate::contacts::contact(&self.store(), id)?;
        Ok(ContactHint {
            summary: contact_summary(&c),
            vcard: crate::contacts::vcard_of(&c),
            contact: c,
            saved_id: id,
        })
    }

    /// Die Kontaktfrage zu dieser Mail nicht mehr zeigen.
    pub fn dismiss_contact_hint(&self, message_id: i64) -> Result<()> {
        self.store()
            .set_setting(&format!("contact_hint.{message_id}"), "dismissed")
    }

    /// Macht aus einer Mail einen Terminvorschlag: Betreff als Titel und das Datum, das im Text steht.
    /// Gespeichert wird erst mit [`MailEngine::save_event`].
    pub fn event_from_message(&self, message_id: i64) -> Result<EventDraft> {
        let (row, _account, raw) = self.loaded(message_id)?;
        let text = mime::parse(&raw)
            .and_then(|m| m.body_text(0).map(|t| t.into_owned()))
            .unwrap_or_default();
        crate::calendar::draft_from_mail(&self.store(), &row.subject, &text, Local::now())
    }

    /// Antwortet auf die Einladung in dieser Mail: Der Termin kommt in den Kalender (oder verschwindet
    /// bei einer Absage), und der Einladende bekommt die Antwort als Mail.
    pub fn answer_invitation(&self, message_id: i64, answer: InviteAnswer) -> Result<SendOutcome> {
        let (row, account, raw) = self.loaded(message_id)?;
        let ics = crate::calendar::invite_text(&raw)
            .map(|t| crate::calendar::parse_ics(&t))
            .unwrap_or_default();
        let Some(mut ev) = ics.events.into_iter().next() else {
            return Err(Mail42Error::NotFound(
                "In dieser Mail steckt keine Einladung.".into(),
            ));
        };
        let own = self.store().own_addresses()?;
        let existing = crate::calendar::find_uid(&self.store(), &ev.uid)?;
        if answer == InviteAnswer::Remove {
            if let Some(e) = &existing {
                crate::calendar::delete(&self.store(), e.id)?;
            }
            return Ok(SendOutcome {
                message: "Aus dem Kalender entfernt".into(),
                warning: String::new(),
            });
        }
        let (status, partstat, word) = match answer {
            InviteAnswer::Accept => ("accepted", "ACCEPTED", "Zugesagt"),
            InviteAnswer::Tentative => ("tentative", "TENTATIVE", "Mit Vorbehalt zugesagt"),
            _ => ("declined", "DECLINED", "Abgesagt"),
        };
        // Wer bin ich in der Teilnehmerliste? Sonst die Adresse des Kontos.
        let me = match ev
            .attendees
            .iter_mut()
            .find(|a| own.contains(&a.email) || a.email == account.email.to_lowercase())
        {
            Some(a) => {
                a.status = partstat.into();
                a.clone()
            }
            None => crate::calendar::Person {
                name: account.name.trim().to_string(),
                email: account.email.to_lowercase(),
                status: partstat.into(),
            },
        };
        {
            let s = self.store();
            s.set_setting(&invite_key(&ev.uid), status)?;
            if answer == InviteAnswer::Decline {
                if let Some(e) = &existing {
                    crate::calendar::delete(&s, e.id)?;
                }
            } else {
                let calendar = match &existing {
                    Some(e) => e.calendar_id,
                    None => crate::calendar::default_calendar(&s)?,
                };
                let remote = crate::calendar::is_remote(&s, calendar);
                crate::calendar::put(&s, calendar, &ev, status, "", "", remote)?;
            }
        }
        let placed = match answer {
            InviteAnswer::Decline => "Abgesagt",
            InviteAnswer::Tentative => "Mit Vorbehalt im Kalender",
            _ => "Im Kalender eingetragen",
        };
        // Eine Antwort geht nur raus, wenn jemand anderes eingeladen hat.
        let organizer = ev.organizer.email.clone();
        if ics.method != "REQUEST" || organizer.is_empty() || own.contains(&organizer) {
            return Ok(SendOutcome {
                message: placed.into(),
                warning: String::new(),
            });
        }
        let mut reply = ev.clone();
        reply.attendees = vec![me.clone()];
        let now = chrono::Utc::now().timestamp();
        let calendar_part = crate::calendar::write_ics(&reply, Some("REPLY"), now);
        let (start, end) = crate::calendar::local_span(&ev);
        let text = format!(
            "{} hat {}: {}\n{}\n",
            me.display(),
            match answer {
                InviteAnswer::Accept => "zugesagt",
                InviteAnswer::Tentative => "mit Vorbehalt zugesagt",
                _ => "abgesagt",
            },
            ev.title,
            crate::calendar::when_label(start, end, ev.all_day)
        );
        let message = compose::invitation_reply(
            &account,
            &organizer,
            &format!("{word}: {}", ev.title),
            &text,
            &calendar_part,
        )?;
        let bytes = message.formatted();
        if account.kind != AccountKind::Imap {
            let s = self.store();
            if let Some(sent) = s
                .folders(account.id)?
                .into_iter()
                .find(|f| f.role == FolderRole::Sent)
            {
                let parsed = mime::summarize(&bytes, now);
                s.insert_message(
                    account.id,
                    sent.id,
                    &crate::store::NewMessage {
                        uid: s.next_local_uid(sent.id)?,
                        parsed: &parsed,
                        seen: true,
                        flagged: false,
                        answered: false,
                        keywords: &[],
                        raw: Some(&bytes),
                    },
                )?;
            }
            s.set_answered(row.id)?;
            return Ok(SendOutcome {
                message: placed.into(),
                warning: "Das Demo-Postfach verschickt die Antwort nicht wirklich.".into(),
            });
        }
        let credential = {
            let scope = self.store().scope();
            oauth::credential(&self.store, &scope, account.id, &oauth::endpoints)?
        };
        if let Err(e) = self.send_over_smtp(&account, &credential, &message) {
            return Ok(SendOutcome {
                message: placed.into(),
                warning: format!("Die Antwort an {organizer} ging nicht raus: {e}"),
            });
        }
        let _ = self.store().set_answered(row.id);
        let free = self.sync_lock.try_lock();
        let _ = imap_sync::file_sent(&self.store, &account, &bytes, None, free.is_ok());
        Ok(SendOutcome {
            message: format!("{placed}, Antwort gesendet"),
            warning: String::new(),
        })
    }

    /// Verbindungen zu Servern mit Kalendern und Adressbüchern (CalDAV, CardDAV).
    pub fn dav_connections(&self) -> Result<Vec<DavConnection>> {
        crate::dav::connections(&self.store())
    }

    /// Verbindet einen Server: prüft die Anmeldung, findet Kalender und Adressbücher und holt alles einmal.
    /// `url` ist die Adresse des Servers, z. B. `cloud.firma.de` oder die volle Adresse aus dessen Einstellungen.
    pub fn add_dav_connection(
        &self,
        url: String,
        username: String,
        password: String,
    ) -> Result<DavConnection> {
        let _guard = self.sync_lock.lock().unwrap_or_else(|p| p.into_inner());
        let id = crate::dav::add(&self.store, &url, &username, &password)?;
        crate::dav::connections(&self.store())?
            .into_iter()
            .find(|c| c.id == id)
            .ok_or_else(|| Mail42Error::NotFound("Die Verbindung wurde nicht gespeichert.".into()))
    }

    /// Mailkonten, deren Kalender und Kontakte sich mit einem Klick verbinden lassen, weil der Anbieter
    /// sie über dieselbe Anmeldung herausgibt (zurzeit Google) und sie noch nicht verbunden sind.
    pub fn calendar_accounts(&self) -> Result<Vec<Account>> {
        let open: Vec<i64> = {
            let s = self.store();
            let mut ids = vec![];
            for a in s.accounts()? {
                if Self::signed_in_with(&s, a.id) == Some(OAuthProvider::Google)
                    && crate::dav::of_account(&s, a.id)?.is_none()
                {
                    ids.push(a.id);
                }
            }
            ids
        };
        Ok(self
            .accounts()?
            .into_iter()
            .filter(|a| open.contains(&a.id))
            .collect())
    }

    /// Verbindet Kalender und Kontakte eines Mailkontos über dessen Anmeldung und holt alles einmal.
    pub fn connect_account_calendar(&self, account_id: i64) -> Result<DavConnection> {
        let _guard = self.sync_lock.lock().unwrap_or_else(|p| p.into_inner());
        let (account, provider) = {
            let s = self.store();
            (s.account(account_id)?, Self::signed_in_with(&s, account_id))
        };
        let urls = match provider {
            Some(OAuthProvider::Google) => crate::dav::google_roots(&account.email).to_vec(),
            Some(OAuthProvider::Microsoft) => {
                return Err(Mail42Error::InvalidInput(
                    "Kalender und Kontakte von Microsoft 365 kann Mail42 noch nicht abgleichen."
                        .into(),
                ))
            }
            None => {
                return Err(Mail42Error::InvalidInput(
                    "Für dieses Konto bitte den Server mit Adresse, Benutzername und Passwort verbinden."
                        .into(),
                ))
            }
        };
        let name = format!("Google ({})", account.email);
        let id =
            crate::dav::add_for_account(&self.store, account_id, &name, &account.email, &urls)?;
        crate::dav::connections(&self.store())?
            .into_iter()
            .find(|c| c.id == id)
            .ok_or_else(|| Mail42Error::NotFound("Die Verbindung wurde nicht gespeichert.".into()))
    }

    /// Google-Kalender ohne Google-Mailkonto (Kai 13.12.2026): bereitet die Anmeldung im Browser vor, nur mit
    /// Erlaubnis für Kalender und Kontakte. Danach `google_calendar_finish` mit derselben Adresse.
    pub fn google_calendar_begin(&self, email: String) -> Result<String> {
        if !email.contains('@') {
            return Err(Mail42Error::InvalidInput("Bitte die Google-Adresse eingeben".into()));
        }
        let provider = OAuthProvider::Google;
        let app = oauth::client_app(&self.store(), provider);
        let mut ends = oauth::endpoints(provider);
        ends.scope = oauth::GOOGLE_CALENDAR_SCOPE;
        let (url, pending) = oauth::begin(provider, ends, app, email.trim())?;
        if let Some(old) = self.oauth_cancel.lock().unwrap().replace(pending.cancelled.clone()) {
            old.store(true, std::sync::atomic::Ordering::Relaxed);
        }
        *self.oauth_pending.lock().unwrap() = Some(pending);
        Ok(url)
    }

    /// Wartet auf die Anmeldung im Browser und verbindet dann Kalender und Kontakte dieses Google-Kontos.
    pub fn google_calendar_finish(&self, email: String) -> Result<DavConnection> {
        let pending = self.oauth_pending.lock().unwrap().take().ok_or_else(|| {
            Mail42Error::InvalidInput("Es läuft gerade keine Anmeldung".into())
        })?;
        let tokens = oauth::finish(pending, std::time::Duration::from_secs(300))?;
        self.oauth_cancel.lock().unwrap().take();
        let refresh = tokens
            .refresh
            .as_deref()
            .ok_or_else(|| Mail42Error::Authentication("Der dauerhafte Schlüssel fehlt".into()))?;
        let secret = oauth::pack_secret(OAuthProvider::Google, refresh);
        let _guard = self.sync_lock.lock().unwrap_or_else(|p| p.into_inner());
        let id = crate::dav::add_google(&self.store, &email, &secret)?;
        crate::dav::connections(&self.store())?
            .into_iter()
            .find(|c| c.id == id)
            .ok_or_else(|| Mail42Error::NotFound("Die Verbindung wurde nicht gespeichert.".into()))
    }

    /// Abonniert einen Kalender per Link (ICS oder webcal://), z. B. Feiertage oder einen geteilten
    /// Kalender. Nur zum Ansehen; wird mit den anderen Verbindungen abgeglichen.
    pub fn add_calendar_subscription(&self, url: String, name: String) -> Result<DavConnection> {
        let _guard = self.sync_lock.lock().unwrap_or_else(|p| p.into_inner());
        let id = crate::dav::add_subscription(&self.store, &url, &name)?;
        crate::dav::connections(&self.store())?
            .into_iter()
            .find(|c| c.id == id)
            .ok_or_else(|| Mail42Error::NotFound("Das Abo wurde nicht gespeichert.".into()))
    }

    /// Trennt die Verbindung. Ihre Kalender und Adressbücher verschwinden aus Mail42, auf dem Server bleibt alles.
    pub fn remove_dav_connection(&self, connection_id: i64) -> Result<()> {
        let _guard = self.sync_lock.lock().unwrap_or_else(|p| p.into_inner());
        crate::dav::remove(&self.store(), connection_id)
    }

    // ---------- Auftrag aus Mail ----------

    /// Liest aus einer Kundenmail heraus, was ein Auftrag braucht: Kunde, Firma, Telefon, Anschrift,
    /// Anliegen. Das Adressbuch hat Vorrang vor dem, was in der Mail steht.
    pub fn order_from_message(&self, message_id: i64) -> Result<OrderDraft> {
        use mail_parser::MimeHeaders as _;
        let (row, _account, raw) = self.loaded(message_id)?;
        let parsed = mime::parse(&raw);
        let text = parsed
            .as_ref()
            .and_then(|m| m.body_text(0).map(|t| t.into_owned()))
            .unwrap_or_default();
        let attachments = parsed
            .as_ref()
            .map(|m| {
                m.attachments()
                    .filter_map(|a| a.attachment_name().map(str::to_string))
                    .collect()
            })
            .unwrap_or_default();
        let s = self.store();
        let known = crate::contacts::by_email(&s, &row.from_email)?;
        let pick = |own: Option<String>, found: String| {
            own.filter(|v| !v.trim().is_empty()).unwrap_or(found)
        };
        let received_iso = chrono::DateTime::from_timestamp(row.date, 0)
            .map(|t| t.with_timezone(&Local).to_rfc3339())
            .unwrap_or_default();
        Ok(OrderDraft {
            message_id,
            customer: pick(
                known.as_ref().map(|c| c.name.clone()),
                if row.from_name.trim().is_empty() {
                    row.from_email.clone()
                } else {
                    row.from_name.clone()
                },
            ),
            company: pick(
                known.as_ref().map(|c| c.company.clone()),
                crate::order::company(&text),
            ),
            email: row.from_email.clone(),
            phone: pick(
                known.as_ref().and_then(|c| c.phones.first().cloned()),
                crate::order::phone(&text),
            ),
            address: pick(
                known.as_ref().map(|c| c.address.replace('\n', ", ")),
                crate::order::address(&text),
            ),
            subject: row.subject.clone(),
            text: crate::order::request(&text),
            received: format::long_date(row.date),
            received_iso,
            message_header: s.message_id_header(message_id),
            attachments,
        })
    }

    /// Der Auftrag als lesbarer Text, zum Einfügen in ES Office.
    pub fn order_text(&self, draft: OrderDraft) -> String {
        crate::order::as_text(&draft)
    }

    pub fn order_setup(&self) -> OrderSetup {
        let s = self.store();
        OrderSetup {
            url: s.setting(crate::order::URL_SETTING).unwrap_or_default(),
            has_token: secrets::password(&s, crate::order::SECRET_ID)
                .map(|t| !t.is_empty())
                .unwrap_or(false),
        }
    }

    /// Adresse und Zugangsschlüssel für die Übergabe an den Leitstand. `token` leer lassen = unverändert,
    /// ein einzelnes „-“ löscht ihn.
    pub fn set_order_setup(&self, url: String, token: String) -> Result<OrderSetup> {
        crate::order::check_url(&url)?;
        {
            let s = self.store();
            s.set_setting(crate::order::URL_SETTING, url.trim())?;
            match token.trim() {
                "" => {}
                "-" => secrets::delete_password(&s, crate::order::SECRET_ID),
                t => secrets::set_password(&s, crate::order::SECRET_ID, t)?,
            }
        }
        Ok(self.order_setup())
    }

    // ---------- KI: Zusammenfassen und Antwortvorschlag ----------

    /// Womit die KI arbeitet und ob noch etwas fehlt.
    pub fn ai_setup(&self) -> AiSetup {
        let settings = self.settings();
        let s = self.store();
        let has = |id| {
            secrets::password(&s, id)
                .map(|t| !t.is_empty())
                .unwrap_or(false)
        };
        let local_url = s.setting(crate::ai::LOCAL_URL_SETTING).unwrap_or_default();
        let local_model = s
            .setting(crate::ai::LOCAL_MODEL_SETTING)
            .unwrap_or_default();
        let has_claude_key = has(crate::ai::CLAUDE_SECRET_ID);
        let has_openai_key = has(crate::ai::OPENAI_SECRET_ID);
        let has_gemini_key = has(crate::ai::GEMINI_SECRET_ID);
        let openai_model = s
            .setting(crate::ai::OPENAI_MODEL_SETTING)
            .unwrap_or_default();
        let gemini_model = s
            .setting(crate::ai::GEMINI_MODEL_SETTING)
            .unwrap_or_default();
        let (ready, hint) = if !settings.ai_enabled {
            (
                false,
                "Die KI ist ausgeschaltet. Keine Mail verlässt das Gerät.".to_string(),
            )
        } else {
            match settings.ai_provider {
                crate::settings::AiProvider::Local => {
                    if local_url.is_empty() || local_model.is_empty() {
                        (
                            false,
                            "Für die eigene KI fehlen noch Adresse und Modell.".to_string(),
                        )
                    } else {
                        (
                            true,
                            "Mails gehen nur an die eigene KI im Firmennetz.".to_string(),
                        )
                    }
                }
                crate::settings::AiProvider::Claude => {
                    if has_claude_key {
                        (
                            true,
                            "Die Mail, zu der du die KI fragst, geht an Claude (Anthropic)."
                                .to_string(),
                        )
                    } else {
                        (false, "Für Claude fehlt noch der Schlüssel.".to_string())
                    }
                }
                crate::settings::AiProvider::OpenAi | crate::settings::AiProvider::Gemini => {
                    let open = settings.ai_provider == crate::settings::AiProvider::OpenAi;
                    let (name, key, model) = if open {
                        ("OpenAI", has_openai_key, &openai_model)
                    } else {
                        ("Gemini (Google)", has_gemini_key, &gemini_model)
                    };
                    if !key {
                        (false, format!("Für {name} fehlt noch der Schlüssel."))
                    } else if model.is_empty() {
                        (false, format!("Für {name} ist noch kein Modell gewählt."))
                    } else {
                        (
                            true,
                            format!("Die Mail, zu der du die KI fragst, geht an {name}."),
                        )
                    }
                }
            }
        };
        AiSetup {
            has_local_key: has(crate::ai::LOCAL_SECRET_ID),
            has_claude_key,
            has_openai_key,
            has_gemini_key,
            openai_model,
            gemini_model,
            local_url,
            local_model,
            ready,
            hint,
        }
    }

    /// Adresse, Modell und Schlüssel für die KI. Schlüssel leer lassen = unverändert, „-“ löscht ihn.
    pub fn set_ai_setup(
        &self,
        local_url: String,
        local_model: String,
        local_key: String,
        claude_key: String,
    ) -> Result<AiSetup> {
        crate::ai::check_local_url(&local_url)?;
        {
            let s = self.store();
            s.set_setting(crate::ai::LOCAL_URL_SETTING, local_url.trim())?;
            s.set_setting(crate::ai::LOCAL_MODEL_SETTING, local_model.trim())?;
            for (id, key) in [
                (crate::ai::LOCAL_SECRET_ID, local_key),
                (crate::ai::CLAUDE_SECRET_ID, claude_key),
            ] {
                match key.trim() {
                    "" => {}
                    "-" => secrets::delete_password(&s, id),
                    k => secrets::set_password(&s, id, k)?,
                }
            }
        }
        Ok(self.ai_setup())
    }

    /// Schlüssel und Modell für OpenAI oder Gemini. Schlüssel leer = unverändert, „-“ löscht ihn.
    /// Für Claude und die eigene KI gibt es [`MailEngine::set_ai_setup`].
    pub fn set_ai_cloud(
        &self,
        provider: crate::settings::AiProvider,
        model: String,
        key: String,
    ) -> Result<AiSetup> {
        let (secret, setting) = match provider {
            crate::settings::AiProvider::OpenAi => {
                (crate::ai::OPENAI_SECRET_ID, crate::ai::OPENAI_MODEL_SETTING)
            }
            crate::settings::AiProvider::Gemini => {
                (crate::ai::GEMINI_SECRET_ID, crate::ai::GEMINI_MODEL_SETTING)
            }
            _ => {
                return Err(Mail42Error::InvalidInput(
                    "Das gilt nur für OpenAI und Gemini.".into(),
                ))
            }
        };
        {
            let s = self.store();
            s.set_setting(setting, model.trim())?;
            match key.trim() {
                "" => {}
                "-" => secrets::delete_password(&s, secret),
                k => secrets::set_password(&s, secret, k)?,
            }
        }
        Ok(self.ai_setup())
    }

    /// Die Modelle, die der Anbieter mit dem hinterlegten Schlüssel anbietet (zum Auswählen).
    /// Für Claude leer: dort wählt Mail42 das Modell selbst.
    pub fn ai_models(&self, provider: crate::settings::AiProvider) -> Result<Vec<String>> {
        let (who, url, key) = {
            let s = self.store();
            match provider {
                crate::settings::AiProvider::OpenAi => (
                    "OpenAI",
                    crate::ai::OPENAI_URL.to_string(),
                    secrets::password(&s, crate::ai::OPENAI_SECRET_ID).unwrap_or_default(),
                ),
                crate::settings::AiProvider::Gemini => (
                    "Gemini",
                    crate::ai::GEMINI_URL.to_string(),
                    secrets::password(&s, crate::ai::GEMINI_SECRET_ID).unwrap_or_default(),
                ),
                crate::settings::AiProvider::Local => (
                    "Die eigene KI",
                    s.setting(crate::ai::LOCAL_URL_SETTING).unwrap_or_default(),
                    secrets::password(&s, crate::ai::LOCAL_SECRET_ID).unwrap_or_default(),
                ),
                crate::settings::AiProvider::Claude => return Ok(vec![]),
            }
        };
        if provider != crate::settings::AiProvider::Local && key.trim().is_empty() {
            return Err(Mail42Error::InvalidInput(format!(
                "Für {who} fehlt noch der Schlüssel."
            )));
        }
        crate::ai::list_models(who, &url, &key)
    }

    /// Fasst eine Mail in wenigen Sätzen zusammen.
    pub fn ai_summary(&self, message_id: i64) -> Result<AiAnswer> {
        self.ask_ai(crate::ai::Task::Summary, message_id)
    }

    /// Schreibt einen Antwortvorschlag zu einer Mail.
    pub fn ai_reply(&self, message_id: i64) -> Result<AiAnswer> {
        self.ask_ai(crate::ai::Task::Reply, message_id)
    }

    /// Ob Mail42 die KI von sich aus fragen darf (Verlauf in einem Satz, Antwort-Bausteine).
    /// Mit eigener KI an, mit Claude nur nach ausdrücklichem Einschalten (kostet je Mail).
    /// UiState `ai_auto`: "1" an, "0" aus, leer = Standard.
    pub fn ai_auto(&self) -> bool {
        let setup = self.ai_setup();
        if !setup.ready {
            return false;
        }
        match self.ui_state("ai_auto".into()).as_str() {
            "1" => true,
            "0" => false,
            _ => self.settings().ai_provider == crate::settings::AiProvider::Local,
        }
    }

    /// Der Verlauf einer Mail in einem Satz („Worum geht's“). Einmal gefragt, bleibt die Antwort gemerkt.
    pub fn ai_gist(&self, message_id: i64) -> Result<AiAnswer> {
        let key = format!("ai.gist.{message_id}");
        if let Some(text) = self.store().setting(&key).filter(|t| !t.is_empty()) {
            return Ok(AiAnswer {
                text,
                source: "gemerkt".into(),
                ..AiAnswer::default()
            });
        }
        let mut answer = self.ask_ai(crate::ai::Task::Gist, message_id)?;
        answer.text = answer
            .text
            .lines()
            .map(str::trim)
            .filter(|l| !l.is_empty())
            .collect::<Vec<_>>()
            .join(" ");
        if answer.source != "Beispiel" {
            self.store().set_setting(&key, &answer.text)?;
        }
        Ok(answer)
    }

    /// KI-Zeilen für die Mailliste (Kai: Liste mit KI vereinfacht, in Pro an/aus). Gemerkte kommen sofort;
    /// mit `fetch_missing` fragt der Kern für bis zu 20 fehlende die KI in einem Aufruf. Ohne KI: leer.
    pub fn ai_list_lines(&self, ids: Vec<i64>, fetch_missing: bool) -> Result<Vec<ListLine>> {
        let mut out = Vec::new();
        let mut missing = Vec::new();
        {
            let s = self.store();
            for id in &ids {
                match s
                    .setting(&format!("ai.line.{id}"))
                    .filter(|t| !t.is_empty())
                {
                    Some(text) => out.push(ListLine { id: *id, text }),
                    None => missing.push(*id),
                }
            }
        }
        if !fetch_missing || missing.is_empty() || !self.settings().ai_enabled {
            return Ok(out);
        }
        missing.truncate(20);
        let (items, demo) = {
            let s = self.store();
            let mut items = Vec::new();
            let mut demo = true;
            for id in &missing {
                let Ok(m) = s.message(*id) else { continue };
                demo &= s
                    .account(m.account_id)
                    .map(|a| a.kind == AccountKind::Demo)
                    .unwrap_or(false);
                let from = if m.from_name.trim().is_empty() || format::is_generic_name(&m.from_name)
                {
                    format::name_from_email(&m.from_email)
                } else {
                    m.from_name.clone()
                };
                items.push((
                    m.id,
                    from,
                    m.subject.clone(),
                    mime::tidy_preview(&m.preview),
                ));
            }
            (items, demo)
        };
        if items.is_empty() {
            return Ok(out);
        }
        // Das Beispielkonto fragt keine KI: es zeigt nur, wie es aussieht.
        let lines: Vec<(i64, String)> = if demo {
            items
                .iter()
                .map(|(id, from, subject, _)| {
                    (
                        *id,
                        format!(
                            "Beispiel: {from} zu {}",
                            subject.chars().take(28).collect::<String>()
                        ),
                    )
                })
                .collect()
        } else {
            let (system, user) = crate::ai::list_prompt(&items);
            let (raw, _) = self.ask_provider(&system, &user)?;
            crate::ai::parse_list_lines(&raw, &missing)
        };
        let s = self.store();
        for (id, text) in lines {
            if !demo {
                s.set_setting(&format!("ai.line.{id}"), &text)?;
            }
            out.push(ListLine { id, text });
        }
        Ok(out)
    }

    /// Aufbereitete Fassung der Mail (Kai: wie in der Zentrale). Ein KI-Aufruf pro Mail, danach gemerkt.
    /// Fehler (KI aus, nicht erreichbar) heißen für die App: einfach die normale Ansicht zeigen.
    pub fn ai_tidy(&self, message_id: i64) -> Result<AiTidy> {
        let key = format!("ai.tidy.{message_id}");
        if let Some(raw) = self.store().setting(&key).filter(|t| !t.is_empty()) {
            let (gist, text) = crate::ai::parse_tidy(&raw);
            return Ok(AiTidy {
                gist,
                text,
                source: "gemerkt".into(),
                note: String::new(),
            });
        }
        let answer = self.ask_ai(crate::ai::Task::Tidy, message_id)?;
        let (gist, text) = crate::ai::parse_tidy(&answer.text);
        if text.trim().is_empty() {
            return Err(Mail42Error::InvalidInput(
                "Die KI hat nichts Lesbares geliefert.".into(),
            ));
        }
        if answer.source != "Beispiel" {
            self.store().set_setting(&key, &answer.text)?;
        }
        Ok(AiTidy {
            gist,
            text,
            source: answer.source,
            note: answer.note,
        })
    }

    /// Drei kurze Antwort-Bausteine zur Mail. Antippen öffnet die Antwort mit diesem Text.
    pub fn ai_reply_options(&self, message_id: i64) -> Result<Vec<ReplyOption>> {
        // Kai 12.12.2026: Zu einer Phishing-Mail bot die KI einen Baustein („Als Phishing melden“) an, der
        // eine Antwort an den Betrüger vorbereitete. Auf Spam, Papierkorb und Mails mit Täuschungs-Warnung
        // gibt es deshalb keine Antwort-Bausteine, und Bausteine, die melden statt antworten, fallen weg.
        if self.looks_suspicious(message_id) {
            return Err(Mail42Error::InvalidInput(
                "Auf verdächtige Mails schlägt Mail42 keine Antwort vor.".into(),
            ));
        }
        let key = format!("ai.opts.{message_id}");
        let cached = self.store().setting(&key).unwrap_or_default();
        let raw = if cached.is_empty() {
            let answer = self.ask_ai(crate::ai::Task::Options, message_id)?;
            if answer.source != "Beispiel" && !crate::ai::parse_options(&answer.text).is_empty() {
                self.store().set_setting(&key, &answer.text)?;
            }
            answer.text
        } else {
            cached
        };
        let out: Vec<ReplyOption> = crate::ai::parse_options(&raw)
            .into_iter()
            .filter(|(label, text)| !crate::ai::reports_instead_of_answering(label, text))
            .map(|(label, text)| ReplyOption { label, text })
            .collect();
        if out.is_empty() {
            return Err(Mail42Error::InvalidInput(
                "Die KI hat keine Vorschläge geliefert.".into(),
            ));
        }
        Ok(out)
    }

    /// Antwort mit einem Baustein: wie [`reply_draft`], der Text steht schon über der Signatur.
    pub fn reply_draft_with(&self, message_id: i64, text: String) -> Result<Draft> {
        let mut d = self.reply_draft(message_id, false)?;
        let rest = d.body.trim_start_matches('\n');
        d.body = if rest.is_empty() {
            format!("{}\n", text.trim())
        } else {
            format!("{}\n\n{}", text.trim(), rest)
        };
        Ok(d)
    }

    /// Diktierten Text in eine saubere Mail verwandeln. `original_id` ist die Mail, auf die
    /// geantwortet wird (0 = neue Mail). Ohne KI kommt der Text nur leicht geglättet zurück.
    pub fn ai_dictation(&self, original_id: i64, spoken: String) -> Result<AiAnswer> {
        let spoken = spoken.trim().to_string();
        if spoken.is_empty() {
            return Err(Mail42Error::InvalidInput("Es kam kein Text an.".into()));
        }
        let plain = || {
            let mut t = spoken.clone();
            if let Some(first) = t.get(..1) {
                t = first.to_uppercase() + &t[1..];
            }
            if !t.ends_with(['.', '!', '?']) {
                t.push('.');
            }
            t
        };
        let settings = self.settings();
        if !settings.ai_enabled || !self.ai_setup().ready {
            return Ok(AiAnswer {
                text: plain(),
                source: "Diktat".into(),
                note: "Ohne KI: der Text so, wie er gesprochen wurde.".into(),
                ..AiAnswer::default()
            });
        }
        let loaded = if original_id != 0 {
            Some(self.loaded(original_id)?)
        } else {
            None
        };
        let demo = match &loaded {
            Some((_, a, _)) => a.kind == AccountKind::Demo,
            None => self
                .store()
                .accounts()?
                .iter()
                .all(|a| a.kind == AccountKind::Demo),
        };
        if demo {
            return Ok(AiAnswer {
                text: format!("Hallo,\n\n{}\n\nViele Grüße", plain()),
                source: "Beispiel".into(),
                note: "Beispielkonto: Dieser Text kommt nicht von einer KI.".into(),
                ..AiAnswer::default()
            });
        }
        let me = match &loaded {
            Some((_, a, _)) => a.name.clone(),
            None => self
                .store()
                .accounts()?
                .first()
                .map(|a| a.name.clone())
                .unwrap_or_default(),
        };
        let (from, subject, date, text) = match &loaded {
            Some((row, _, raw)) => (
                if row.from_name.trim().is_empty() {
                    row.from_email.clone()
                } else {
                    format!("{} <{}>", row.from_name, row.from_email)
                },
                row.subject.clone(),
                format::long_date(row.date),
                mime::parse(raw)
                    .as_ref()
                    .and_then(|m| m.body_text(0).map(|t| t.into_owned()))
                    .unwrap_or_default(),
            ),
            None => Default::default(),
        };
        let mail = crate::ai::Mail {
            from: &from,
            subject: &subject,
            date: &date,
            text: &text,
            me: &me,
        };
        let (system, user) =
            crate::ai::dictation_prompt(&spoken, &me, loaded.as_ref().map(|_| &mail));
        let (text, source) = self.ask_provider(&system, &user)?;
        Ok(AiAnswer {
            text,
            source: source.into(),
            ..AiAnswer::default()
        })
    }

    /// Rechtschreibung und Zeichensetzung prüfen (Kai 14.12.2026). Ohne KI feste Regeln, mit KI das ganze
    /// Lektorat. Nur der eigene Text, das Zitat darunter bleibt außen vor.
    pub fn check_text(&self, text: String) -> Result<crate::textcheck::TextCheck> {
        use crate::textcheck as tc;
        let own = tc::own_part(&text).trim().to_string();
        let rules = tc::rule_fixes(&own);
        if own.is_empty() {
            return Ok(tc::TextCheck { fixes: Vec::new(), note: "Noch kein Text zum Prüfen.".into(), ai: false });
        }
        let settings = self.settings();
        let demo = self.store().accounts()?.iter().all(|a| a.kind == AccountKind::Demo);
        if !settings.ai_enabled || !self.ai_setup().ready || demo {
            return Ok(tc::TextCheck {
                fixes: rules,
                note: "Ohne KI: Tippfehler, Leerzeichen und Satzanfänge geprüft. Mit KI auch Kommas und Grammatik.".into(),
                ai: false,
            });
        }
        let cut: String = own.chars().take(6000).collect();
        let (system, user) = tc::prompt(&cut);
        match self.ask_provider(&system, &user) {
            Ok((answer, _)) => Ok(tc::TextCheck { fixes: tc::merge(tc::parse_ai(&answer, &own), rules), note: String::new(), ai: true }),
            Err(_) => Ok(tc::TextCheck {
                fixes: rules,
                note: "Die KI war nicht erreichbar, nur einfache Regeln geprüft.".into(),
                ai: false,
            }),
        }
    }

    /// Anhänge in Alltagssprache finden: „letzte Rechnung von PayPal“, „Fotos von Anna“, „pdf Angebot“.
    /// Die neuesten zuerst; Füllwörter zählen nicht, Mehrzahl findet auch die Einzahl.
    pub fn find_attachments(&self, query: String) -> Result<Vec<AttachmentEntry>> {
        const FILL: &[&str] = &[
            "zeig",
            "zeige",
            "mir",
            "die",
            "der",
            "das",
            "den",
            "dem",
            "des",
            "von",
            "vom",
            "mit",
            "ein",
            "eine",
            "einen",
            "alle",
            "letzte",
            "letzten",
            "letzter",
            "neueste",
            "neuesten",
            "aktuelle",
            "aktuellen",
            "bitte",
            "such",
            "suche",
            "finde",
            "find",
            "anhang",
            "anhänge",
            "datei",
            "dateien",
            "und",
            "im",
            "in",
            "aus",
            "für",
            "an",
            "zu",
            "zum",
            "zur",
            "the",
            "from",
            "of",
            "last",
            "latest",
        ];
        let lower = query.to_lowercase();
        let mut kind = None;
        let mut words = vec![];
        for w in lower.split(|c: char| !c.is_alphanumeric() && c != '-' && c != '.' && c != '@') {
            if w.is_empty() || FILL.contains(&w) {
                continue;
            }
            match w {
                "pdf" | "pdfs" => kind = Some("pdf"),
                "bild" | "bilder" | "foto" | "fotos" | "photo" | "photos" => kind = Some("image"),
                _ => words.push(w.to_string()),
            }
        }
        let all = self.attachment_overview(None)?;
        let stem = |w: &str| -> Vec<String> {
            let mut v = vec![w.to_string()];
            for end in ["en", "n", "s", "e"] {
                if let Some(base) = w.strip_suffix(end) {
                    if base.chars().count() >= 4 {
                        v.push(base.to_string());
                    }
                }
            }
            v
        };
        let mut out: Vec<AttachmentEntry> = all
            .into_iter()
            .filter(|a| kind.is_none_or(|k| a.kind == k))
            .filter(|a| {
                let hay = format!("{} {} {}", a.name, a.sender, a.subject).to_lowercase();
                words
                    .iter()
                    .all(|w| stem(w).iter().any(|v| hay.contains(v.as_str())))
            })
            .collect();
        out.sort_by_key(|a| std::cmp::Reverse(a.timestamp));
        out.truncate(60);
        Ok(out)
    }

    /// Die Mailkette als Chat. `None`, wenn es keine Kette ist (Einzelmail, Newsletter) — dann
    /// bleibt die normale Ansicht.
    pub fn chat_view(&self, message_id: i64) -> Result<Option<ChatView>> {
        const LONG: usize = 420;
        let (own, own_names, members) = {
            let s = self.store();
            let row = s.message(message_id)?;
            if row.is_newsletter || row.is_invoice || row.has_invite {
                return Ok(None);
            }
            // Weiterleitungen sind kein Gespräch: Sie bleiben in der aufgeräumten Ansicht.
            if crate::clean::is_forward(&row.subject, "") {
                return Ok(None);
            }
            let own = s.own_addresses()?;
            let own_names: std::collections::HashSet<String> = s
                .accounts()?
                .iter()
                .map(|a| a.name.trim().to_lowercase())
                .filter(|n| n.contains(' '))
                .collect();
            let rows: Vec<crate::store::MsgRow> = s
                .list(&crate::store::MessageFilter::Everything, None, 3000)?
                .into_iter()
                .filter(|m| m.account_id == row.account_id)
                .collect();
            let threads = crate::threads::assign(&rows);
            let mine = rows
                .iter()
                .position(|m| m.id == message_id)
                .map(|i| threads[i].clone());
            let mut members: Vec<crate::store::MsgRow> = match mine {
                Some(t) => rows
                    .iter()
                    .zip(&threads)
                    .filter(|(_, th)| **th == t)
                    .map(|(m, _)| m.clone())
                    .collect(),
                None => vec![row.clone()],
            };
            members.sort_by_key(|m| m.date);
            // Dieselbe Mail kann in mehreren Ordnern liegen (z. B. Gesendet und Eingang).
            let mut seen = std::collections::HashSet::new();
            members.retain(|m| {
                m.message_id.trim().is_empty() || seen.insert(m.message_id.trim().to_lowercase())
            });
            let skip = members.len().saturating_sub(20);
            (own, own_names, members.split_off(skip))
        };
        let is_me = |who: &str| {
            let w = who.to_lowercase();
            own.iter().any(|a| w.contains(a.as_str()))
                || own_names.contains(crate::chat::short_name(who).to_lowercase().as_str())
        };
        let mut stored = vec![];
        let mut quoted = vec![];
        let mut reply_to = message_id;
        for m in &members {
            let text = match self.loaded(m.id) {
                Ok((_, _, raw)) => mime::parse(&raw)
                    .and_then(|p| p.body_text(0).map(|t| t.into_owned()))
                    .unwrap_or_default(),
                Err(_) => m.preview.clone(),
            };
            let mine = own.contains(&m.from_email.trim().to_lowercase());
            if !mine {
                reply_to = m.id;
            }
            let forward = crate::clean::is_forward(&m.subject, &text);
            if m.id == message_id && forward {
                return Ok(None);
            }
            // Was jemand nur weitergeleitet hat, gehört nicht ins Gespräch.
            if let Some(c) = crate::clean::split(&text).filter(|_| !forward) {
                if !c.earlier.is_empty() {
                    quoted = c.earlier;
                }
            }
            stored.push(crate::chat::Said {
                message_id: m.id,
                who: if m.from_name.is_empty() {
                    crate::chat::short_name(&m.from_email)
                } else {
                    m.from_name.clone()
                },
                mine,
                at: m.date,
                when: String::new(),
                text: crate::chat::essence(&text),
            });
        }
        let said = crate::chat::assemble(stored, quoted, is_me);
        // Chat nur bei echtem Hin und Her: mindestens zwei, die sich abwechseln, und entweder
        // eine eigene Nachricht dabei oder mindestens drei Nachrichten.
        let turns = said
            .windows(2)
            .filter(|w| w[0].who != w[1].who || w[0].mine != w[1].mine)
            .count();
        if said.len() < 2 || turns == 0 || (!said.iter().any(|s| s.mine) && said.len() < 3) {
            return Ok(None);
        }
        let now = Local::now();
        let mut last_day = String::new();
        let mut others: Vec<String> = vec![];
        let bubbles = said
            .into_iter()
            .map(|b| {
                let day = if b.at > 0 {
                    crate::format::chat_day(b.at, now)
                } else {
                    b.when
                        .split(" um ")
                        .next()
                        .unwrap_or("")
                        .trim()
                        .trim_end_matches(',')
                        .to_string()
                };
                let day_label = if day == last_day {
                    String::new()
                } else {
                    day.clone()
                };
                last_day = day;
                if !b.mine && !others.contains(&b.who) {
                    others.push(b.who.clone());
                }
                let more = b.text.chars().count() > LONG;
                let text = if more {
                    let cut: String = b.text.chars().take(LONG - 20).collect();
                    let end = cut.rfind([' ', '\n']).unwrap_or(cut.len());
                    format!("{} …", cut[..end].trim_end())
                } else {
                    b.text.clone()
                };
                ChatBubble {
                    message_id: b.message_id,
                    who: b.who,
                    mine: b.mine,
                    text,
                    full: b.text,
                    more,
                    time_label: if b.at > 0 {
                        crate::format::clock(b.at)
                    } else {
                        b.when
                            .split(" um ")
                            .nth(1)
                            .unwrap_or("")
                            .trim()
                            .trim_end_matches(" Uhr")
                            .to_string()
                    },
                    day_label,
                }
            })
            .collect();
        let title = match others.len() {
            0 => String::new(),
            1 => others[0].clone(),
            2 => format!("{}, {}", others[0], others[1]),
            n => format!("{}, {} + {}", others[0], others[1], n - 2),
        };
        Ok(Some(ChatView {
            bubbles,
            reply_to,
            title,
        }))
    }

    /// Antwort aus dem Chat: eine ganz normale Mail an `reply_to` mit Anrede, dem Text, Signatur
    /// und zitiertem Verlauf (der kommt beim Senden dazu). Nur der Entwurf, gesendet wird extra.
    pub fn chat_reply(&self, reply_to: i64, text: String) -> Result<Draft> {
        let text = text.trim().to_string();
        if text.is_empty() {
            return Err(Mail42Error::InvalidInput("Es steht noch nichts da.".into()));
        }
        let (row, own) = {
            let s = self.store();
            (s.message(reply_to)?, s.own_addresses()?)
        };
        // Anrede wie in der Kette üblich.
        let mut own_openers = vec![];
        let mut their_opener = None;
        if let Some(view) = self.chat_view(reply_to)? {
            for b in view.bubbles.iter().filter(|b| b.message_id != 0) {
                if let Ok((m, _, raw)) = self.loaded(b.message_id) {
                    let t = mime::parse(&raw)
                        .and_then(|p| p.body_text(0).map(|t| t.into_owned()))
                        .unwrap_or_default();
                    if let Some(o) = crate::chat::first_line_opener(&t) {
                        if own.contains(&m.from_email.trim().to_lowercase()) {
                            own_openers.push(o);
                        } else {
                            their_opener = Some(o);
                        }
                    }
                }
            }
        }
        // Die eigene Anrede passt nur, wenn sie an dieselbe Person ging; sonst neu wählen.
        let first = row
            .from_name
            .split_whitespace()
            .next()
            .unwrap_or("")
            .to_lowercase();
        own_openers.retain(|o| first.is_empty() || o.to_lowercase().contains(&first));
        let name = if row.from_name.is_empty() {
            row.from_email.clone()
        } else {
            row.from_name.clone()
        };
        let hello = crate::chat::salutation(&own_openers, their_opener.as_deref(), &name);
        let mut d = self.reply_draft(reply_to, false)?;
        let rest = d.body.trim_start_matches('\n').to_string();
        let closing = if rest.trim().is_empty() {
            "Viele Grüße\n".to_string()
        } else {
            rest
        };
        d.body = format!("{hello}\n\n{text}\n\n{closing}");
        Ok(d)
    }

    /// „Das bin ich“: eine weitere eigene Adresse (z. B. die private). Mails von ihr warnen nicht mehr.
    pub fn add_own_address(&self, email: String) -> Result<()> {
        let email = email.trim().to_lowercase();
        if !email.contains('@') || email.contains(['\n', ' ']) {
            return Err(Mail42Error::InvalidInput(
                "Das ist keine Mailadresse.".into(),
            ));
        }
        let s = self.store();
        let mut list: Vec<String> = s
            .setting("own_extra")
            .unwrap_or_default()
            .split('\n')
            .filter(|a| !a.is_empty())
            .map(str::to_string)
            .collect();
        if !list.contains(&email) {
            list.push(email);
        }
        s.set_setting("own_extra", &list.join("\n"))
    }

    /// Womit Deep Thought spricht.
    pub fn voice_setup(&self) -> VoiceSetup {
        let s = self.store();
        let has = |id| {
            secrets::password(&s, id)
                .map(|t| !t.is_empty())
                .unwrap_or(false)
        };
        let provider = s
            .setting(crate::voice::PROVIDER_SETTING)
            .unwrap_or_default();
        let has_openai_key = has(crate::voice::OPENAI_SECRET_ID);
        let has_eleven_key = has(crate::voice::ELEVEN_SECRET_ID);
        let hint = match provider.as_str() {
            "openai" if has_openai_key => "Natürliche Stimme von OpenAI. Was Deep Thought vorliest, geht dafür an OpenAI (ein paar Cent je Antwort).",
            "elevenlabs" if has_eleven_key => "Natürliche Stimme von ElevenLabs. Was Deep Thought vorliest, geht dafür an ElevenLabs (ein paar Cent je Antwort).",
            "openai" | "elevenlabs" => "Für die natürliche Stimme fehlt noch der Schlüssel. Bis dahin spricht die Stimme des Geräts.",
            _ => "Die eingebaute Stimme des Geräts. Kostenlos, nichts verlässt das Gerät.",
        }
        .to_string();
        VoiceSetup {
            voice: s.setting(crate::voice::VOICE_SETTING).unwrap_or_default(),
            provider,
            has_openai_key,
            has_eleven_key,
            hint,
        }
    }

    /// Stimmen aus dem ElevenLabs-Konto zum Auswählen. `key` leer = den gespeicherten Schlüssel nehmen.
    pub fn eleven_voices(&self, key: String) -> Result<Vec<VoiceChoice>> {
        let key = if key.trim().is_empty() {
            secrets::password(&self.store(), crate::voice::ELEVEN_SECRET_ID).unwrap_or_default()
        } else {
            key.trim().to_string()
        };
        if key.is_empty() {
            return Err(Mail42Error::InvalidInput(
                "Bitte zuerst den ElevenLabs-Schlüssel eintragen.".into(),
            ));
        }
        Ok(crate::voice::eleven_voices(crate::voice::ELEVEN_URL, &key)?
            .into_iter()
            .map(|(id, name, description)| VoiceChoice {
                id,
                name,
                description,
            })
            .collect())
    }

    /// Stimme einstellen. Schlüssel leer = unverändert, „-“ löscht ihn.
    pub fn set_voice_setup(
        &self,
        provider: String,
        voice: String,
        openai_key: String,
        eleven_key: String,
    ) -> Result<VoiceSetup> {
        let provider = match provider.trim() {
            "openai" | "elevenlabs" => provider.trim().to_string(),
            _ => String::new(),
        };
        {
            let s = self.store();
            s.set_setting(crate::voice::PROVIDER_SETTING, &provider)?;
            s.set_setting(crate::voice::VOICE_SETTING, voice.trim())?;
            for (id, key) in [
                (crate::voice::OPENAI_SECRET_ID, openai_key),
                (crate::voice::ELEVEN_SECRET_ID, eleven_key),
            ] {
                match key.trim() {
                    "" => {}
                    "-" => secrets::delete_password(&s, id),
                    k => secrets::set_password(&s, id, k)?,
                }
            }
        }
        Ok(self.voice_setup())
    }

    /// Text mit der natürlichen Stimme vorlesen: MP3. Leer = keine Stimme aus dem Netz eingestellt,
    /// dann liest die Oberfläche mit der eingebauten Stimme des Geräts.
    pub fn speak(&self, text: String) -> Result<Vec<u8>> {
        let text = crate::voice::speakable(&text);
        if text.is_empty() {
            return Ok(vec![]);
        }
        let (provider, voice, openai, eleven) = {
            let s = self.store();
            (
                s.setting(crate::voice::PROVIDER_SETTING)
                    .unwrap_or_default(),
                s.setting(crate::voice::VOICE_SETTING).unwrap_or_default(),
                secrets::password(&s, crate::voice::OPENAI_SECRET_ID).unwrap_or_default(),
                secrets::password(&s, crate::voice::ELEVEN_SECRET_ID).unwrap_or_default(),
            )
        };
        match provider.as_str() {
            "openai" if !openai.is_empty() => {
                crate::voice::speak_openai(crate::voice::OPENAI_URL, &openai, &voice, &text)
            }
            "elevenlabs" if !eleven.is_empty() => {
                crate::voice::speak_eleven(crate::voice::ELEVEN_URL, &eleven, &voice, &text)
            }
            _ => Ok(vec![]),
        }
    }

    /// Text so, wie die eingebaute Stimme ihn vorlesen soll (ohne Markdown und Links).
    pub fn speakable_text(&self, text: String) -> String {
        crate::voice::speakable(&text)
    }

    /// Deep Thought: freier Chat mit der eingestellten KI (Claude oder eigene KI).
    /// `turns` ist das bisherige Gespräch, der letzte Beitrag ist die neue Frage.
    /// Ist ein Postfach-Server (MCP) eingetragen, darf Claude dessen Werkzeuge benutzen.
    /// Will Deep Thought etwas senden, löschen oder verschieben, steht das in `action`; erst
    /// `ai_confirm` führt es aus.
    pub fn ai_chat(&self, turns: Vec<AiChatTurn>) -> Result<AiAnswer> {
        let settings = self.settings();
        if !settings.ai_enabled {
            return Err(Mail42Error::InvalidInput(
                "Die KI ist ausgeschaltet. Einschalten geht in den Einstellungen unter „KI“."
                    .into(),
            ));
        }
        // Nur die letzten Beiträge mitschicken, damit lange Gespräche nicht ausufern.
        let mut turns: Vec<(bool, String)> = turns
            .into_iter()
            .filter(|t| !t.text.trim().is_empty())
            .map(|t| (t.from_me, t.text.chars().take(20_000).collect()))
            .collect();
        while turns.first().is_some_and(|t| !t.0) {
            turns.remove(0);
        }
        if turns.len() > 40 {
            turns.drain(..turns.len() - 40);
            while turns.first().is_some_and(|t| !t.0) {
                turns.remove(0);
            }
        }
        if turns.last().map(|t| t.0) != Some(true) {
            return Err(Mail42Error::InvalidInput(
                "Es fehlt noch eine Frage.".into(),
            ));
        }
        let (claude_key, mcp_url) = {
            let s = self.store();
            (
                secrets::password(&s, crate::ai::CLAUDE_SECRET_ID).unwrap_or_default(),
                s.setting(crate::mcp::URL_SETTING).unwrap_or_default(),
            )
        };
        let system = crate::ai::BIG_THOUGHT_SYSTEM;
        match self.compatible_ai() {
            Some((who, source, url, model, key)) => {
                let text = if who == "Die eigene KI" {
                    crate::ai::ask_local_turns(&url, &model, &key, system, &turns)?
                } else {
                    crate::ai::ask_compatible(who, &url, &model, &key, system, &turns)?
                };
                Ok(AiAnswer {
                    text,
                    source: source.into(),
                    note: if mcp_url.trim().is_empty() {
                        String::new()
                    } else {
                        format!("{who} kann noch nicht ins Postfach schauen, das kann bisher nur Claude.")
                    },
                    ..AiAnswer::default()
                })
            }
            None => {
                // Werkzeuge: immer der eigene Kalender, dazu das Postfach, wenn ein Server eingetragen ist.
                let mut tools = crate::bt_calendar::tools();
                // Kai 12.12.2026: die eigenen Postfächer aller Konten, wie der Firmen-Server sie kann.
                tools.extend(crate::bt_mail::tools());
                let mut note = String::new();
                let mut client = None;
                if !mcp_url.trim().is_empty() {
                    match self
                        .mcp_client()
                        .and_then(|c| c.map(|mut c| c.tools().map(|t| (c, t))).transpose())
                    {
                        Ok(Some((c, t))) => {
                            tools.extend(t);
                            client = Some(c);
                        }
                        Ok(None) => {}
                        Err(e) => note = format!("Ohne Postfach geantwortet: {e}"),
                    }
                }
                let mut system = format!(
                    "{system}\n\n{}\n\n{}",
                    crate::bt_calendar::today_line(),
                    crate::bt_calendar::HINT
                );
                system.push_str("\n\n");
                system.push_str(crate::bt_mail::HINT);
                if client.is_some() {
                    system.push_str("\n\n");
                    system.push_str(crate::ai::BIG_THOUGHT_TOOLS);
                }
                let mut sources: Vec<&str> = Vec::new();
                let mut run = |name: &str, args: &serde_json::Value| {
                    if crate::bt_mail::is_local(name) {
                        if !sources.contains(&"Mails") {
                            sources.push("Mails");
                        }
                        return crate::bt_mail::run(self, name, args);
                    }
                    if crate::bt_calendar::is_local(name) {
                        if !sources.contains(&"Kalender") {
                            sources.push("Kalender");
                        }
                        return crate::bt_calendar::run(self, name, args);
                    }
                    if !sources.contains(&"Postfach") {
                        sources.push("Postfach");
                    }
                    match client.as_mut() {
                        Some(c) => match c.call(name, args) {
                            Ok((text, false)) => Ok(text),
                            Ok((text, true)) => Err(text),
                            Err(e) => Err(e.to_string()),
                        },
                        None => Err("Kein Postfach-Server verbunden.".into()),
                    }
                };
                let ask_first = |name: &str| {
                    if crate::bt_mail::is_local(name) {
                        crate::bt_mail::needs_confirmation(name)
                    } else if crate::bt_calendar::is_local(name) {
                        crate::bt_calendar::needs_confirmation(name)
                    } else {
                        crate::mcp::needs_confirmation(name)
                    }
                };
                let outcome = crate::ai::claude_with_tools(
                    crate::ai::CLAUDE_URL,
                    &claude_key,
                    &system,
                    &turns,
                    &tools,
                    &mut run,
                    &ask_first,
                )?;
                let label = |extra: Option<&str>| {
                    let mut all: Vec<&str> = sources.clone();
                    if let Some(x) = extra {
                        if !all.contains(&x) {
                            all.push(x);
                        }
                    }
                    if all.is_empty() {
                        "Claude".to_string()
                    } else {
                        format!("Claude · {}", all.join(" · "))
                    }
                };
                Ok(match outcome {
                    crate::ai::ToolChat::Done(text, _) => AiAnswer {
                        text,
                        source: label(None),
                        note,
                        ..AiAnswer::default()
                    },
                    crate::ai::ToolChat::Confirm { text, tool, args } => {
                        let mails = crate::bt_mail::is_local(&tool);
                        let local = crate::bt_calendar::is_local(&tool);
                        let action_text = if mails {
                            crate::bt_mail::describe(self, &tool, &args)
                        } else if local {
                            crate::bt_calendar::describe(self, &tool, &args)
                        } else {
                            crate::mcp::describe(&tool, &args)
                        };
                        AiAnswer {
                            text: if text.is_empty() {
                                "Soll ich das so machen?".into()
                            } else {
                                text
                            },
                            source: label(Some(if mails { "Mails" } else if local { "Kalender" } else { "Postfach" })),
                            note,
                            action: serde_json::json!({ "tool": tool, "args": args }).to_string(),
                            action_text,
                        }
                    }
                })
            }
        }
    }

    /// Führt aus, was Deep Thought vorgeschlagen und der Nutzer bestätigt hat (`AiAnswer::action`).
    /// Gibt einen kurzen Satz zum Ergebnis zurück.
    pub fn ai_confirm(&self, action: String) -> Result<String> {
        let parsed: serde_json::Value = serde_json::from_str(&action)
            .map_err(|_| Mail42Error::InvalidInput("Diese Aktion ist nicht mehr gültig.".into()))?;
        let tool = parsed["tool"].as_str().unwrap_or_default();
        if tool.is_empty() {
            return Err(Mail42Error::InvalidInput(
                "Diese Aktion ist nicht mehr gültig.".into(),
            ));
        }
        if crate::bt_mail::is_local(tool) {
            return crate::bt_mail::run(self, tool, &parsed["args"])
                .map_err(Mail42Error::InvalidInput);
        }
        if crate::bt_calendar::is_local(tool) {
            return crate::bt_calendar::run(self, tool, &parsed["args"])
                .map_err(Mail42Error::InvalidInput);
        }
        let mut client = self.mcp_client()?.ok_or_else(|| {
            Mail42Error::InvalidInput("Der Postfach-Server ist noch nicht eingetragen.".into())
        })?;
        let (text, error) = client.call(tool, &parsed["args"])?;
        let short: String = text.trim().chars().take(600).collect();
        if error {
            return Err(Mail42Error::Connection(if short.is_empty() {
                "Der Postfach-Server hat das abgelehnt.".into()
            } else {
                short
            }));
        }
        Ok(if short.is_empty() {
            "Erledigt.".into()
        } else {
            format!("Erledigt. {short}")
        })
    }

    /// Vorschläge von Deep Thought für die Startseite (höchstens `limit`): Termine aus Mails und offene
    /// Antworten. Leer, wenn der Nutzer sie ausgeschaltet hat (UiState `bt_suggestions` = „0“).
    pub fn big_thought_suggestions(&self, limit: u32) -> Result<Vec<BtSuggestion>> {
        crate::bt_suggest::suggestions(self, limit.clamp(1, 20) as usize)
    }

    /// Einen Vorschlag nicht mehr zeigen.
    pub fn dismiss_suggestion(&self, key: String) -> Result<()> {
        crate::bt_suggest::dismiss(self, &key)
    }

    /// Adresse des Postfach-Servers (MCP) und ob ein Schlüssel gespeichert ist.
    pub fn mcp_setup(&self) -> McpSetup {
        let s = self.store();
        McpSetup {
            url: s.setting(crate::mcp::URL_SETTING).unwrap_or_default(),
            has_token: secrets::password(&s, crate::mcp::SECRET_ID)
                .map(|t| !t.is_empty())
                .unwrap_or(false),
            signed_in: crate::mcp_auth::load(&s).is_some(),
        }
    }

    /// Anmeldung beim Postfach-Server im Browser beginnen (für Server, die das verlangen, wie der eigene
    /// Firmenserver). Speichert die Adresse und liefert die Seite, die die App im Browser öffnet. Danach
    /// `mcp_sign_in_finish` aufrufen (im Hintergrund, es wartet auf den Browser).
    pub fn mcp_sign_in_begin(&self, url: String) -> Result<String> {
        self.mcp_sign_in_cancel();
        let (browser, pending) = crate::mcp_auth::begin(&url)?;
        self.store()
            .set_setting(crate::mcp::URL_SETTING, url.trim())?;
        *self.mcp_cancel.lock().unwrap() = Some(pending.cancelled.clone());
        *self.mcp_pending.lock().unwrap() = Some(pending);
        Ok(browser)
    }

    /// Wartet (bis zu 5 Minuten) auf die Anmeldung im Browser und speichert sie sicher auf dem Gerät.
    pub fn mcp_sign_in_finish(&self) -> Result<McpSetup> {
        let pending =
            self.mcp_pending.lock().unwrap().take().ok_or_else(|| {
                Mail42Error::InvalidInput("Es läuft gerade keine Anmeldung.".into())
            })?;
        let result = crate::mcp_auth::finish(pending, std::time::Duration::from_secs(300));
        *self.mcp_cancel.lock().unwrap() = None;
        let (saved, tokens) = result?;
        if saved.refresh.is_empty() {
            // Ohne dauerhaften Schlüssel hielte die Anmeldung nur kurz: dann wenigstens für diese Sitzung.
            crate::mcp_auth::remember(&saved.server, &tokens);
            return Err(Mail42Error::Authentication(
                "Angemeldet, aber der Server gibt keinen dauerhaften Schlüssel heraus. Nach einem Neustart ist eine neue Anmeldung nötig.".into(),
            ));
        }
        {
            let s = self.store();
            secrets::set_password(&s, crate::mcp_auth::SECRET_ID, &saved.to_json())?;
            // Die Anmeldung ersetzt einen alten festen Schlüssel.
            secrets::delete_password(&s, crate::mcp::SECRET_ID);
        }
        crate::mcp_auth::remember(&saved.server, &tokens);
        Ok(self.mcp_setup())
    }

    pub fn mcp_sign_in_cancel(&self) {
        if let Some(flag) = self.mcp_cancel.lock().unwrap().take() {
            flag.store(true, std::sync::atomic::Ordering::Relaxed);
        }
        self.mcp_pending.lock().unwrap().take();
    }

    /// Abmelden: die gespeicherte Anmeldung vom Gerät löschen.
    pub fn mcp_sign_out(&self) -> McpSetup {
        {
            let s = self.store();
            secrets::delete_password(&s, crate::mcp_auth::SECRET_ID);
        }
        crate::mcp_auth::forget();
        self.mcp_setup()
    }

    /// Speichert Adresse und Schlüssel des Postfach-Servers. Schlüssel leer = unverändert, „-“ löscht ihn.
    /// Eine leere Adresse schaltet den Zugriff aufs Postfach ab.
    pub fn set_mcp_setup(&self, url: String, token: String) -> Result<McpSetup> {
        crate::mcp::check_url(&url)?;
        {
            let s = self.store();
            s.set_setting(crate::mcp::URL_SETTING, url.trim())?;
            match token.trim() {
                "" => {}
                "-" => secrets::delete_password(&s, crate::mcp::SECRET_ID),
                t => secrets::set_password(&s, crate::mcp::SECRET_ID, t)?,
            }
        }
        Ok(self.mcp_setup())
    }

    /// Prüft die Verbindung zum Postfach-Server und sagt in einem Satz, was er anbietet.
    pub fn mcp_check(&self) -> Result<String> {
        let mut client = self.mcp_client()?.ok_or_else(|| {
            Mail42Error::InvalidInput("Der Postfach-Server ist noch nicht eingetragen.".into())
        })?;
        let tools = client.tools()?;
        Ok(match tools.len() {
            0 => "Verbunden, aber der Server bietet keine Werkzeuge an.".into(),
            1 => "Verbunden. Deep Thought kann 1 Werkzeug benutzen.".into(),
            n => format!("Verbunden. Deep Thought kann {n} Werkzeuge benutzen."),
        })
    }

    /// Übergibt den Auftrag an den Leitstand und gibt einen Satz für die Meldung zurück.
    pub fn send_order(&self, draft: OrderDraft) -> Result<String> {
        let (url, token) = {
            let s = self.store();
            (
                s.setting(crate::order::URL_SETTING).unwrap_or_default(),
                secrets::password(&s, crate::order::SECRET_ID).unwrap_or_default(),
            )
        };
        let said = crate::order::send(&url, &token, &draft, env!("CARGO_PKG_VERSION"))?;
        // Merken, dass diese Mail schon übergeben wurde.
        self.store()
            .set_setting(&format!("order_sent:{}", draft.message_id), &said)?;
        Ok(said)
    }

    // ---------- Abwesenheitsnotiz ----------

    /// Die Abwesenheitsnotiz dieses Kontos, so wie sie auf dem Mailserver steht.
    /// Kann das Konto sie nicht über Mail42 einstellen, ist `supported` falsch und `hint` sagt, warum.
    pub fn out_of_office(&self, account_id: i64) -> Result<OutOfOffice> {
        let account = self.store().account(account_id)?;
        if account.kind == AccountKind::Demo {
            let saved = self.store().setting(&format!("out_of_office:{account_id}"));
            let (mut state, _) = crate::sieve::read_script(saved.as_deref().unwrap_or_default());
            state.supported = true;
            state.active = saved.is_some_and(|s| s.starts_with("# aktiv"));
            state.hint = "Beispielkonto: Die Notiz wird nur zum Ausprobieren gespeichert.".into();
            return Ok(state);
        }
        let unsupported = |hint: String| {
            Ok(OutOfOffice {
                hint,
                ..OutOfOffice::default()
            })
        };
        let password = match self.sieve_password(account_id)? {
            Some(p) => p,
            None => {
                return unsupported(
                    "Bei diesem Anbieter stellst du die Abwesenheitsnotiz im Webmail ein (Google Mail oder Outlook im Browser).".into(),
                )
            }
        };
        match crate::sieve::load(&self.sieve_params(&account, &password)) {
            Ok(state) => Ok(state),
            Err(Mail42Error::Connection(why)) => unsupported(why),
            Err(e) => Err(e),
        }
    }

    /// Speichert die Notiz und schaltet sie ein oder aus. Gibt den neuen Stand zurück.
    pub fn set_out_of_office(&self, account_id: i64, state: OutOfOffice) -> Result<OutOfOffice> {
        let account = self.store().account(account_id)?;
        if account.kind == AccountKind::Demo {
            if state.active && state.text.trim().is_empty() {
                return Err(Mail42Error::InvalidInput(
                    "Bitte einen Text für die Abwesenheitsnotiz schreiben.".into(),
                ));
            }
            let script = crate::sieve::script(&state, &[], "");
            let head = if state.active { "# aktiv\n" } else { "# aus\n" };
            self.store().set_setting(
                &format!("out_of_office:{account_id}"),
                &format!("{head}{script}"),
            )?;
            return self.out_of_office(account_id);
        }
        let password = self.sieve_password(account_id)?.ok_or_else(|| {
            Mail42Error::InvalidInput(
                "Bei diesem Anbieter stellst du die Abwesenheitsnotiz im Webmail ein.".into(),
            )
        })?;
        crate::sieve::save(
            &self.sieve_params(&account, &password),
            &state,
            std::slice::from_ref(&account.email),
        )?;
        self.out_of_office(account_id)
    }

    /// Gleicht Kalender und Adressbücher jetzt mit ihren Servern ab und sagt in einem Satz, was passiert ist.
    pub fn sync_calendars(&self) -> Result<String> {
        let _guard = self.sync_lock.lock().unwrap_or_else(|p| p.into_inner());
        if crate::dav::connections(&self.store())?.is_empty() {
            return Ok(
                "Kein Server verbunden. Kalender und Kontakte liegen nur auf diesem Gerät.".into(),
            );
        }
        let (moved, errors) = crate::dav::sync_all(&self.store);
        if let Some(first) = errors.into_iter().next() {
            return Err(Mail42Error::Connection(first));
        }
        let changes = moved.pulled + moved.pushed + moved.removed;
        Ok(match changes {
            0 => "Alles aktuell".into(),
            1 => "1 Änderung abgeglichen".into(),
            n => format!("{n} Änderungen abgeglichen"),
        })
    }

    /// Alle Kontakte, alphabetisch; mit Suchtext nur die passenden.
    pub fn contacts(&self, search: Option<String>) -> Result<Vec<Contact>> {
        crate::contacts::list(&self.store(), search.as_deref())
    }

    /// Legt den Kontakt an (`id` 0) oder ändert ihn, und gibt ihn fertig beschriftet zurück.
    pub fn save_contact(&self, contact: Contact) -> Result<Contact> {
        let s = self.store();
        let id = crate::contacts::save(&s, &contact)?;
        crate::contacts::contact(&s, id)
    }

    pub fn delete_contact(&self, contact_id: i64) -> Result<()> {
        crate::contacts::delete(&self.store(), contact_id)
    }

    /// Der Absender dieser Mail als Kontakt: der vorhandene Eintrag, sonst ein Vorschlag zum Speichern (`id` 0).
    pub fn contact_from_message(&self, message_id: i64) -> Result<Contact> {
        let s = self.store();
        let row = s.message(message_id)?;
        if let Some(found) = crate::contacts::by_email(&s, &row.from_email)? {
            return Ok(found);
        }
        let name = if row.from_name.trim().is_empty() {
            row.from_email.clone()
        } else {
            row.from_name.trim().to_string()
        };
        let (first, last) = match row.from_name.trim().rsplit_once(' ') {
            Some((f, l)) => (f.to_string(), l.to_string()),
            None => (row.from_name.trim().to_string(), String::new()),
        };
        Ok(Contact {
            id: 0,
            book_id: 0,
            initials: format::initials(&name),
            avatar_color: format::avatar_color(&row.from_email),
            name,
            first_name: first,
            last_name: last,
            company: String::new(),
            emails: vec![row.from_email.to_lowercase()],
            phones: vec![],
            address: String::new(),
            notes: String::new(),
            subtitle: row.from_email.to_lowercase(),
            section: String::new(),
            book_name: String::new(),
        })
    }
}

fn invite_key(uid: &str) -> String {
    format!("invite_status:{uid}")
}

impl MailEngine {
    /// Die Frage, ob der Termin aus dieser Mail in den Kalender soll. Nicht bei eigenen Mails, Newslettern,
    /// Rechnungen und echten Einladungen (die haben ihre eigene Karte).
    fn hint_of(&self, row: &MsgRow, text: &str, sender: &str) -> Result<Option<EventHint>> {
        let s = self.store();
        let own = s.own_addresses()?.contains(&row.from_email.to_lowercase());
        let outgoing = matches!(row.role, FolderRole::Sent | FolderRole::Drafts);
        let known = crate::calendar::hint_state(&s, row.id)?.is_some();
        if !known && (own || outgoing || row.is_newsletter || row.is_invoice || row.has_invite) {
            return Ok(None);
        }
        crate::calendar::mail_hint(
            &s,
            row.id,
            &row.subject,
            text,
            sender,
            row.date,
            Local::now(),
        )
    }

    /// Den Absender als Kontakt vorschlagen: Name aus dem Absender, Firma, Telefon und Anschrift aus dem
    /// eigenen Text der Mail (ohne zitierten Verlauf). Nichts, wenn er schon im Adressbuch steht.
    fn contact_hint_of(&self, row: &MsgRow, text: &str) -> Result<Option<ContactHint>> {
        let s = self.store();
        let state = s.setting(&format!("contact_hint.{}", row.id)).unwrap_or_default();
        if state == "dismissed" {
            return Ok(None);
        }
        if let Some(id) = state.strip_prefix("saved:").and_then(|v| v.parse::<i64>().ok()) {
            return Ok(crate::contacts::contact(&s, id).ok().map(|c| ContactHint {
                summary: contact_summary(&c),
                vcard: crate::contacts::vcard_of(&c),
                contact: c,
                saved_id: id,
            }));
        }
        let email = row.from_email.trim().to_lowercase();
        if email.is_empty() || crate::contacts::by_email(&s, &email)?.is_some() {
            // Kai 28.12.2026: Der Absender ist bekannt (z. B. ein Kollege leitet eine Anfrage weiter). Dann die
            // erste fremde, noch unbekannte Person aus dem Text anbieten, mit Name und Nummer daneben.
            let own_addrs = s.own_addresses()?;
            let known = |m: &str| -> bool {
                m == email || own_addrs.contains(m) || crate::contacts::by_email(&s, m).ok().flatten().is_some()
            };
            let Some(contact) = third_party_contact(text, &known) else {
                return Ok(None);
            };
            return Ok(Some(ContactHint {
                summary: contact_summary(&contact),
                vcard: crate::contacts::vcard_of(&contact),
                contact,
                saved_id: 0,
            }));
        }
        let own = crate::order::request(text);
        let name = row.from_name.trim();
        let name = if name.contains('@') { "" } else { name };
        let address = crate::order::address(&own).replacen(", ", "\n", 1);
        let phone = crate::order::phone(&own);
        let mut company = crate::order::company(&own);
        if company.eq_ignore_ascii_case(name) {
            company.clear();
        }
        let contact = Contact {
            id: 0,
            book_id: 0,
            name: name.to_string(),
            first_name: String::new(),
            last_name: String::new(),
            company,
            emails: vec![email],
            phones: if phone.is_empty() { vec![] } else { vec![phone] },
            address,
            notes: String::new(),
            initials: String::new(),
            avatar_color: String::new(),
            subtitle: String::new(),
            section: String::new(),
            book_name: String::new(),
        };
        Ok(Some(ContactHint {
            summary: contact_summary(&contact),
            vcard: crate::contacts::vcard_of(&contact),
            contact,
            saved_id: 0,
        }))
    }

    /// Mit welchem Anbieter das Konto modern angemeldet ist. `None` bei Konten mit Passwort.
    fn signed_in_with(s: &Store, account_id: i64) -> Option<OAuthProvider> {
        let secret = secrets::password(s, account_id).ok()?;
        oauth::unpack_secret(&secret).map(|(provider, _)| provider)
    }

    /// Das Konto, das Einladungen verschickt: das mit der Adresse des Einladenden, sonst das erste.
    fn inviter(s: &Store, organizer: &str) -> Result<Option<crate::store::AccountRow>> {
        let accounts = s.accounts()?;
        Ok(accounts
            .iter()
            .find(|a| !organizer.is_empty() && a.email.eq_ignore_ascii_case(organizer))
            .or_else(|| accounts.first())
            .cloned())
    }

    /// Verschickt eine Kalendermail und legt sie unter „Gesendet“ ab. true = wirklich gesendet,
    /// false = Demo-Postfach (nur abgelegt).
    fn deliver_calendar(
        &self,
        account: &crate::store::AccountRow,
        message: &lettre::Message,
    ) -> Result<bool> {
        let bytes = message.formatted();
        if account.kind != AccountKind::Imap {
            let s = self.store();
            if let Some(sent) = s
                .folders(account.id)?
                .into_iter()
                .find(|f| f.role == FolderRole::Sent)
            {
                let parsed = mime::summarize(&bytes, chrono::Utc::now().timestamp());
                s.insert_message(
                    account.id,
                    sent.id,
                    &crate::store::NewMessage {
                        uid: s.next_local_uid(sent.id)?,
                        parsed: &parsed,
                        seen: true,
                        flagged: false,
                        answered: false,
                        keywords: &[],
                        raw: Some(&bytes),
                    },
                )?;
            }
            return Ok(false);
        }
        let credential = {
            let scope = self.store().scope();
            oauth::credential(&self.store, &scope, account.id, &oauth::endpoints)?
        };
        self.send_over_smtp(account, &credential, message)?;
        let free = self.sync_lock.try_lock();
        let _ = imap_sync::file_sent(&self.store, account, &bytes, None, free.is_ok());
        Ok(true)
    }

    /// Die Einladung in einer Mail, für die Karte über dem Text.
    fn invitation_of(&self, row: &MsgRow, raw: &[u8]) -> Option<Invitation> {
        use crate::calendar as cal;
        let ics = cal::parse_ics(&cal::invite_text(raw)?);
        let ev = ics.events.first()?;
        let s = self.store();
        let own = s.own_addresses().unwrap_or_default();
        let existing = cal::find_uid(&s, &ev.uid).ok().flatten();
        let my_status = existing
            .as_ref()
            .map(|e| e.my_status.clone())
            .filter(|st| !st.is_empty())
            .or_else(|| s.setting(&invite_key(&ev.uid)))
            .unwrap_or_default();
        let kind = match ics.method.as_str() {
            "REQUEST" => InviteKind::Request,
            "CANCEL" => InviteKind::Cancel,
            "REPLY" => InviteKind::Reply,
            _ => InviteKind::Info,
        };
        if kind == InviteKind::Reply {
            // Die Antwort steht ab jetzt auch im eigenen Termin. Klappt das nicht, bleibt die Karte trotzdem lesbar.
            let _ = cal::apply_reply(&s, ev);
        }
        let cancelled = kind == InviteKind::Cancel || ev.cancelled;
        let status_text = if cancelled {
            "Der Termin wurde abgesagt.".to_string()
        } else if kind == InviteKind::Reply {
            let who = ev.attendees.first().cloned().unwrap_or_default();
            let name = if who.display().is_empty() {
                if row.from_name.is_empty() {
                    row.from_email.clone()
                } else {
                    row.from_name.clone()
                }
            } else {
                who.display()
            };
            match who.status.as_str() {
                "ACCEPTED" => format!("{name} hat zugesagt."),
                "DECLINED" => format!("{name} hat abgesagt."),
                "TENTATIVE" => format!("{name} hat mit Vorbehalt zugesagt."),
                _ => format!("{name} hat geantwortet."),
            }
        } else {
            match my_status.as_str() {
                "accepted" => "Du hast zugesagt.".into(),
                "tentative" => "Du hast mit Vorbehalt zugesagt.".into(),
                "declined" => "Du hast abgesagt.".into(),
                _ => String::new(),
            }
        };
        let (start, end) = cal::local_span(ev);
        let can_answer = !cancelled
            && matches!(kind, InviteKind::Request | InviteKind::Info)
            && !own.contains(&ev.organizer.email);
        Some(Invitation {
            kind,
            title: if ev.title.is_empty() {
                row.subject.clone()
            } else {
                ev.title.clone()
            },
            when_label: cal::when_label(start, end, ev.all_day),
            repeat_label: match cal::repeat_of(&ev.rrule) {
                RepeatRule::None => String::new(),
                RepeatRule::Daily => "Jeden Tag".into(),
                RepeatRule::Weekly => "Jede Woche".into(),
                RepeatRule::EveryTwoWeeks => "Alle zwei Wochen".into(),
                RepeatRule::Monthly => "Jeden Monat".into(),
                RepeatRule::Yearly => "Jedes Jahr".into(),
                RepeatRule::Custom => "Wiederholt sich".into(),
            },
            location: ev.location.clone(),
            organizer: ev.organizer.display(),
            status_text,
            my_status,
            event_id: existing.as_ref().map(|e| e.id).unwrap_or(0),
            conflicts: if can_answer {
                cal::conflicts(&s, ev).unwrap_or_default()
            } else {
                vec![]
            },
            can_answer,
            can_remove: cancelled && existing.is_some(),
        })
    }
}

/// Zuordnung Konto → hinterlegtes Anbieterzeichen, nach Name, Mailadresse und Posteingangsserver.
pub(crate) fn brand_for(label: &str, email: &str, imap_host: &str) -> &'static str {
    let label = label.to_lowercase();
    let domain = email.rsplit('@').next().unwrap_or("").to_lowercase();
    let host = imap_host.to_lowercase();
    let any = |keys: &[&str]| keys.iter().any(|k| domain.contains(k) || host.contains(k));
    if label.contains("klug") {
        "klug"
    } else if any(&["gmail.", "googlemail.", "google."]) {
        "google"
    } else if any(&[
        "outlook.",
        "hotmail.",
        "live.",
        "msn.",
        "office365.",
        "microsoft",
    ]) {
        "microsoft"
    } else if any(&["strato."]) || label.contains("strato") {
        "strato"
    } else {
        ""
    }
}

fn account_label(a: &crate::store::AccountRow) -> String {
    if !a.label.trim().is_empty() {
        a.label.trim().to_string()
    } else if a.kind == AccountKind::Demo {
        a.name.clone()
    } else {
        format::provider_label(&a.email)
    }
}

/// Domain einer Firma. Bei Sammelanbietern (Gmail, GMX …) sagt die Domain nichts über die Firma.
fn company_domain(email: &str) -> Option<String> {
    let domain = email.rsplit('@').next()?.to_lowercase();
    const SHARED: [&str; 16] = [
        "gmail.",
        "googlemail.",
        "outlook.",
        "hotmail.",
        "live.",
        "msn.",
        "icloud.",
        "me.com",
        "gmx.",
        "web.de",
        "t-online.",
        "yahoo.",
        "posteo.",
        "mailbox.org",
        "freenet.",
        "proton",
    ];
    if domain.is_empty() || !email.contains('@') || SHARED.iter().any(|s| domain.starts_with(s)) {
        None
    } else {
        Some(domain)
    }
}

/// Wohin eine Mail soll: in den Ordner mit einer Rolle (Papierkorb, Archiv) oder in einen bestimmten.
enum Relocate {
    Role(FolderRole),
    Folder(i64),
}

fn folder_icon(role: FolderRole) -> SidebarIcon {
    match role {
        FolderRole::Inbox => SidebarIcon::Inbox,
        FolderRole::Sent => SidebarIcon::Sent,
        FolderRole::Drafts => SidebarIcon::Drafts,
        FolderRole::Archive => SidebarIcon::Archive,
        FolderRole::Trash => SidebarIcon::Trash,
        FolderRole::Junk => SidebarIcon::Junk,
        FolderRole::Other => SidebarIcon::Folder,
    }
}

impl MailEngine {
    /// Nachricht samt Konto und vollständigem Inhalt. Große Mails werden bei Bedarf nachgeladen.
    /// Liegt im Spam oder Papierkorb, oder Mail42 warnt vor Täuschung (gefälschter Absender, falsche Links).
    pub(crate) fn looks_suspicious(&self, message_id: i64) -> bool {
        let Ok((row, _account, raw)) = self.loaded(message_id) else {
            return false;
        };
        let (role, own_names, own_addresses) = {
            let s = self.store();
            let role = s.folder(row.folder_id).map(|f| f.role).ok();
            let names: std::collections::HashSet<String> = s
                .accounts()
                .unwrap_or_default()
                .iter()
                .filter(|a| a.kind == AccountKind::Imap && !a.name.trim().is_empty())
                .map(|a| a.name.trim().to_lowercase())
                .collect();
            (role, names, s.own_addresses().unwrap_or_default())
        };
        if matches!(role, Some(FolderRole::Junk) | Some(FolderRole::Trash)) {
            return true;
        }
        mime::parse(&raw)
            .map(|m| {
                let html = m
                    .html_part(0)
                    .filter(|p| matches!(p.body, mail_parser::PartType::Html(_)))
                    .and_then(|_| m.body_html(0))
                    .map(|h| h.into_owned());
                !safety::warnings(&m, html.as_deref(), &own_names, &own_addresses).is_empty()
            })
            .unwrap_or(false)
    }

    /// Wie `loaded`, für andere Teile des Kerns (Ablage).
    pub(crate) fn loaded_pub(&self, message_id: i64) -> Result<(crate::store::MsgRow, crate::store::AccountRow, Vec<u8>)> {
        self.loaded(message_id)
    }

    fn loaded(
        &self,
        message_id: i64,
    ) -> Result<(crate::store::MsgRow, crate::store::AccountRow, Vec<u8>)> {
        let (row, raw, account, folder_path) = {
            let s = self.reader();
            let row = s.message(message_id)?;
            let raw = s.raw(message_id)?;
            let account = s.account(row.account_id)?;
            let path = s.folder_path_of(message_id)?;
            (row, raw, account, path)
        };
        let raw = match raw {
            Some(r) => r,
            None => {
                let r = imap_sync::fetch_raw(&self.store, &account, &folder_path, row.uid)?;
                // Mit dem Inhalt auch die Vorschau in der Liste nachziehen (vorher kannte Mail42 nur den Kopf).
                let parsed = mime::summarize(&r, row.date);
                self.store().store_full(message_id, &r, &parsed)?;
                r
            }
        };
        let (raw, _) = self.unlocked(account.id, raw);
        Ok((row, account, raw))
    }

    /// Öffnet eine verschlüsselte Mail mit dem Schlüssel des Kontos. Auf der Platte bleibt sie
    /// verschlüsselt. Gewöhnliche Mails kommen unverändert zurück.
    fn unlocked(&self, account_id: i64, raw: Vec<u8>) -> (Vec<u8>, Protection) {
        // Der schnelle Blick spart bei gewöhnlichen Mails das Zerlegen.
        let has = |needle: &[u8]| {
            raw.windows(needle.len())
                .any(|w| w.eq_ignore_ascii_case(needle))
        };
        if !has(b"-----BEGIN PGP MESSAGE-----") && !has(b"application/pgp-encrypted") {
            return (raw, Protection::default());
        }
        let (secret, keys) = {
            let s = self.store();
            (
                secrets::password(&s, pgp_secret_id(account_id)).ok(),
                s.pgp_keys().unwrap_or_default(),
            )
        };
        let known: Vec<String> = keys.iter().map(|k| k.armored.clone()).collect();
        let Some((plain, p)) = crate::pgp::unwrap_mail(&raw, secret.as_deref(), &known) else {
            return (raw, Protection::default());
        };
        let signer = p
            .signed_by
            .as_ref()
            .and_then(|f| keys.iter().find(|k| &k.fingerprint == f))
            .map(|k| k.user_id.clone())
            .unwrap_or_default();
        let note = if !p.problem.is_empty() {
            p.problem.clone()
        } else if !p.signed {
            "Diese Mail kam verschlüsselt an.".to_string()
        } else if signer.is_empty() {
            "Diese Mail kam verschlüsselt an. Die Unterschrift lässt sich nicht prüfen, weil der Schlüssel des Absenders fehlt.".to_string()
        } else {
            format!("Diese Mail kam verschlüsselt an. Die Unterschrift von {signer} ist gültig.")
        };
        (
            plain,
            Protection {
                encrypted: true,
                readable: p.problem.is_empty(),
                signed: p.signed,
                signer,
                note,
            },
        )
    }

    fn derived(&self, message_id: i64, kind: DraftKind) -> Result<Draft> {
        let signature = self.settings().signature;
        let (_row, account, raw) = self.loaded(message_id)?;
        let signature = signature::for_account(&self.store(), account.id, &signature);
        let own = self.store().own_addresses()?;
        compose::derived_draft(&account, &own, message_id, &raw, kind, &signature)
    }

    fn push(&self, grace: i64) -> SyncReport {
        let _guard = self.sync_lock.lock().unwrap_or_else(|p| p.into_inner());
        let mut report = SyncReport {
            accounts_synced: 0,
            new_messages: 0,
            errors: vec![],
            offline: vec![],
        };
        let accounts = self.store().accounts().unwrap_or_default();
        let due = chrono::Utc::now().timestamp() - grace;
        for a in &accounts {
            let (flags, moves) = {
                let s = self.store();
                (
                    s.pending_flags(a.id)
                        .map(|p| !p.is_empty())
                        .unwrap_or(false)
                        || s.pending_keywords(a.id)
                            .map(|p| !p.is_empty())
                            .unwrap_or(false),
                    s.pending_moves(a.id, due).unwrap_or_default(),
                )
            };
            if a.kind != AccountKind::Imap {
                // Ohne Server (Demo-Postfach) gilt die Verschiebung nach der Bedenkzeit einfach.
                let s = self.store();
                for m in &moves {
                    if let Err(e) = s.settle_move_locally(m.id) {
                        report.errors.push(format!("{}: {e}", a.name));
                    }
                }
                continue;
            }
            if !flags && moves.is_empty() {
                continue;
            }
            match imap_sync::push_only(&self.store, a, grace) {
                Ok(()) => report.accounts_synced += 1,
                Err(e) => report.errors.push(format!("{}: {e}", a.name)),
            }
        }
        report
    }

    fn relocate(&self, ids: Vec<i64>, to: Relocate) -> Result<MoveOutcome> {
        let s = self.store();
        let now = chrono::Utc::now().timestamp();
        let mut moved = vec![];
        let mut erased = 0;
        let mut target_name = String::new();
        let mut foreign = false;
        for id in ids {
            let Ok(row) = s.message(id) else { continue }; // inzwischen verschwunden
            let folders = s.folders(row.account_id)?;
            let target = match &to {
                Relocate::Folder(folder_id) => {
                    // Verschieben geht nur innerhalb desselben Kontos; fremde Mails bleiben liegen.
                    let Some(f) = folders.iter().find(|f| f.id == *folder_id) else {
                        foreign = true;
                        continue;
                    };
                    Some((f.id, f.name.clone()))
                }
                Relocate::Role(FolderRole::Trash) if row.role == FolderRole::Trash => None,
                Relocate::Role(role) => {
                    let found = folders.iter().find(|f| f.role == *role);
                    Some(match found {
                        Some(f) => (f.id, f.name.clone()),
                        None => {
                            // Ordner fehlt noch: lokal anlegen, der Server bekommt ihn beim Übertragen.
                            let (leaf, name) = match role {
                                FolderRole::Archive => ("Archive", "Archiv"),
                                _ => ("Trash", "Papierkorb"),
                            };
                            let delim = folders
                                .first()
                                .map(|f| f.delim.clone())
                                .unwrap_or_else(|| "/".into());
                            // Manche Server legen alles unter INBOX ab.
                            let prefix = format!("INBOX{delim}");
                            let nested = folders.iter().any(|f| f.path.starts_with(&prefix))
                                && folders.iter().all(|f| {
                                    f.role == FolderRole::Inbox || f.path.starts_with(&prefix)
                                });
                            let path = if nested {
                                format!("{prefix}{leaf}")
                            } else {
                                leaf.to_string()
                            };
                            (
                                s.upsert_folder(row.account_id, &path, name, *role, 0, &delim)?,
                                name.to_string(),
                            )
                        }
                    })
                }
            };
            match target {
                Some((folder_id, _)) if folder_id == row.folder_id => continue, // liegt schon dort
                Some((folder_id, name)) => {
                    if s.move_origin(id)? == Some(folder_id) {
                        // Zurück an den Ursprung, bevor der Server gefolgt ist: einfach zurücknehmen.
                        s.undo_move(id)?;
                    } else {
                        s.begin_move(id, Some(folder_id), now)?;
                    }
                    target_name = name;
                }
                None => {
                    s.begin_move(id, None, now)?;
                    erased += 1;
                }
            }
            moved.push(id);
        }
        let n = moved.len();
        let mails = if n == 1 {
            "1 Mail".to_string()
        } else {
            format!("{n} Mails")
        };
        let message = if n == 0 {
            if foreign {
                "Verschieben geht nur innerhalb desselben Kontos.".to_string()
            } else {
                "Nichts zu verschieben".to_string()
            }
        } else if erased == n {
            format!("{mails} endgültig gelöscht")
        } else {
            match to {
                Relocate::Role(FolderRole::Trash) => format!("{mails} gelöscht"),
                Relocate::Role(FolderRole::Archive) => format!("{mails} archiviert"),
                _ => format!("{mails} nach „{target_name}“ verschoben"),
            }
        };
        Ok(MoveOutcome {
            ids: moved,
            message,
            undo_seconds: imap_sync::UNDO_SECONDS as u32,
        })
    }

    /// Das Passwort des Kontos; `None` bei der modernen Anmeldung (Google, Microsoft).
    fn sieve_password(&self, account_id: i64) -> Result<Option<String>> {
        let scope = self.store().scope();
        Ok(
            match oauth::credential(&self.store, &scope, account_id, &oauth::endpoints)? {
                Credential::Password(p) => Some(p),
                Credential::Bearer(_) => None,
            },
        )
    }

    fn sieve_params<'a>(
        &self,
        account: &'a crate::store::AccountRow,
        password: &'a str,
    ) -> crate::sieve::Params<'a> {
        // Üblich ist Port 4190; für Tests und Sonderfälle lässt er sich im Datenordner umstellen.
        let port = self
            .store()
            .setting("sieve_port")
            .and_then(|p| p.parse().ok())
            .unwrap_or(4190);
        crate::sieve::Params {
            host: &account.imap_host,
            port,
            security: account.imap_security,
            username: &account.username,
            password,
        }
    }

    fn change_flags(&self, id: i64, seen: Option<bool>, flagged: Option<bool>) -> Result<()> {
        let s = self.store();
        let row = s.message(id)?;
        s.set_local_flags(id, seen, flagged)?;
        if s.account(row.account_id)?.kind == AccountKind::Imap {
            s.queue_flags(id)?;
        }
        Ok(())
    }
}

/// „Morgen um 08:00“ mitten im Satz: „… bis morgen um 08:00“.
impl MailEngine {
    fn write_work_state(
        &self,
        message_ids: Vec<i64>,
        state: WorkState,
        who: Option<&str>,
    ) -> Result<usize> {
        let own = self.team_name();
        let s = self.store();
        let count = message_ids.len();
        for id in message_ids {
            let row = s.message(id)?;
            let account = s.account(row.account_id)?;
            let me = match who {
                Some(name) => name.to_string(),
                None if own.is_empty() => account.name.clone(),
                None => own.clone(),
            };
            let old = crate::team::team_atoms(&row.keywords);
            let mut new: Vec<String> = vec![];
            if let Some(atom) = crate::team::state_atom(state) {
                new.push(atom.to_string());
                new.push(crate::team::who_atom(&me));
            }
            let mut keywords: Vec<String> = row
                .keywords
                .split('\n')
                .filter(|k| !k.is_empty() && !crate::team::is_team_atom(k))
                .map(str::to_string)
                .collect();
            keywords.extend(new.iter().cloned());
            s.set_keywords(id, &keywords)?;
            if account.kind == AccountKind::Imap {
                for gone in old.iter().filter(|k| !new.contains(k)) {
                    s.queue_keyword(id, gone, false)?;
                }
                for atom in &new {
                    s.queue_keyword(id, atom, true)?;
                }
            }
        }
        Ok(count)
    }

    fn ask_ai(&self, task: crate::ai::Task, message_id: i64) -> Result<AiAnswer> {
        use crate::ai::Task;
        let settings = self.settings();
        if !settings.ai_enabled {
            return Err(Mail42Error::InvalidInput(
                "Die KI ist ausgeschaltet. Einschalten geht oben rechts über „KI“.".into(),
            ));
        }
        let (row, account, raw) = self.loaded(message_id)?;
        let text = mime::parse(&raw)
            .as_ref()
            .and_then(|m| m.body_text(0).map(|t| t.into_owned()))
            .unwrap_or_default();
        if text.trim().is_empty() {
            return Err(Mail42Error::InvalidInput(
                "Diese Mail hat keinen Text, den die KI lesen könnte.".into(),
            ));
        }
        let from = if row.from_name.trim().is_empty() {
            row.from_email.clone()
        } else {
            format!("{} <{}>", row.from_name, row.from_email)
        };
        // Das Beispielkonto fragt niemanden: Es zeigt, wie das Ergebnis aussieht.
        if account.kind == AccountKind::Demo {
            let who = if row.from_name.trim().is_empty() {
                row.from_email.as_str()
            } else {
                row.from_name.as_str()
            };
            let text = match task {
                Task::Summary => format!(
                    "{who} schreibt zum Thema „{}“. Mit einer verbundenen KI stehen hier zwei bis vier Sätze dazu, worum es geht und was zu tun ist.",
                    row.subject
                ),
                Task::Reply => format!(
                    "Guten Tag,\n\nvielen Dank für Ihre Nachricht zu „{}“. Mit einer verbundenen KI steht hier ein fertiger Antwortvorschlag.\n\nViele Grüße",
                    row.subject
                ),
                Task::Gist => format!(
                    "Beispiel: {who} und du klärt „{}“; mit einer verbundenen KI steht hier der Stand in einem Satz.",
                    row.subject.trim_start_matches("Re: ").trim_start_matches("AW: ")
                ),
                Task::Tidy => format!(
                    "KURZ: Beispiel: {who} schreibt zu „{}“; mit einer verbundenen KI steht hier die Einordnung.\n---\n{}",
                    row.subject,
                    text.trim()
                ),
                Task::Options => r#"[{"label":"Bestätigen","text":"Hallo,\n\ndas passt so, vielen Dank. Ich bestätige [Termin].\n\nViele Grüße"},{"label":"Rückruf anbieten","text":"Hallo,\n\ndanke für die Nachricht. Ich rufe Sie dazu kurz an, wann passt es Ihnen am besten?\n\nViele Grüße"},{"label":"Angebot folgt","text":"Hallo,\n\nvielen Dank, das Angebot schicke ich Ihnen bis [Datum].\n\nViele Grüße"}]"#.to_string(),
            };
            return Ok(AiAnswer {
                text,
                source: "Beispiel".into(),
                note: "Beispielkonto: Dieser Text kommt nicht von einer KI.".into(),
                ..AiAnswer::default()
            });
        }
        let mail = crate::ai::Mail {
            from: &from,
            subject: &row.subject,
            date: &format::long_date(row.date),
            text: &text,
            me: &account.name,
        };
        let (system, user, cut) = crate::ai::prompt(task, &mail);
        let (text, source) = self.ask_provider(&system, &user)?;
        Ok(AiAnswer {
            text,
            source: source.into(),
            note: if cut {
                "Die Mail war sehr lang. Die KI hat nur den Anfang gelesen.".into()
            } else {
                String::new()
            },
            ..AiAnswer::default()
        })
    }

    /// Anbieter mit der verbreiteten Chat-Schnittstelle (eigene KI, OpenAI, Gemini):
    /// Name für Meldungen, Name für die Quellenzeile, Adresse, Modell, Schlüssel. `None` = Claude.
    fn compatible_ai(&self) -> Option<(&'static str, &'static str, String, String, String)> {
        use crate::settings::AiProvider as P;
        let provider = self.settings().ai_provider;
        let s = self.store();
        let get = |k: &str| s.setting(k).unwrap_or_default();
        let key = |id| secrets::password(&s, id).unwrap_or_default();
        match provider {
            P::Claude => None,
            P::Local => Some((
                "Die eigene KI",
                "Eigene KI",
                get(crate::ai::LOCAL_URL_SETTING),
                get(crate::ai::LOCAL_MODEL_SETTING),
                key(crate::ai::LOCAL_SECRET_ID),
            )),
            P::OpenAi => Some((
                "OpenAI",
                "OpenAI",
                crate::ai::OPENAI_URL.to_string(),
                get(crate::ai::OPENAI_MODEL_SETTING),
                key(crate::ai::OPENAI_SECRET_ID),
            )),
            P::Gemini => Some((
                "Gemini",
                "Gemini",
                crate::ai::GEMINI_URL.to_string(),
                get(crate::ai::GEMINI_MODEL_SETTING),
                key(crate::ai::GEMINI_SECRET_ID),
            )),
        }
    }

    /// Fragt die eingestellte KI (Claude, eigene KI, OpenAI oder Gemini) mit festem Auftrag und Text.
    pub(crate) fn ask_provider(&self, system: &str, user: &str) -> Result<(String, &'static str)> {
        if let Some((who, source, url, model, key)) = self.compatible_ai() {
            if who == "Die eigene KI" {
                return Ok((
                    crate::ai::ask_local(&url, &model, &key, system, user)?,
                    source,
                ));
            }
            let turns = [(true, user.to_string())];
            return Ok((
                crate::ai::ask_compatible(who, &url, &model, &key, system, &turns)?,
                source,
            ));
        }
        let claude_key = {
            let s = self.store();
            secrets::password(&s, crate::ai::CLAUDE_SECRET_ID).unwrap_or_default()
        };
        Ok((
            crate::ai::ask_claude(crate::ai::CLAUDE_URL, &claude_key, system, user)?,
            "Claude",
        ))
    }
}

fn lower_first(text: &str) -> String {
    if text.starts_with("Heute") || text.starts_with("Morgen") {
        text[..1].to_lowercase() + &text[1..]
    } else {
        text.to_string()
    }
}

fn unsubscribed_key(email: &str) -> String {
    format!("unsubscribed:{}", email.trim().to_lowercase())
}

/// Grobe Sorte eines Anhangs für Filter und Symbol.
fn attachment_kind(name: &str, mime_type: &str) -> &'static str {
    let ext = name.rsplit('.').next().unwrap_or("").to_lowercase();
    if ext == "pdf" || mime_type == "application/pdf" {
        "pdf"
    } else if mime_type.starts_with("image/")
        || matches!(
            ext.as_str(),
            "jpg" | "jpeg" | "png" | "gif" | "webp" | "heic" | "bmp" | "tif" | "tiff"
        )
    {
        "image"
    } else if matches!(
        ext.as_str(),
        "doc"
            | "docx"
            | "xls"
            | "xlsx"
            | "ppt"
            | "pptx"
            | "odt"
            | "ods"
            | "odp"
            | "txt"
            | "csv"
            | "rtf"
    ) {
        "document"
    } else {
        "other"
    }
}

/// Ordner-ID → „Gesendet“ bzw. „Gesendet · Klug“, wenn es mehrere Konten gibt.
pub(crate) fn place_labels(s: &Store) -> std::collections::HashMap<i64, String> {
    let mut out = std::collections::HashMap::new();
    let accounts = s.accounts().unwrap_or_default();
    let several = accounts.len() > 1;
    for a in &accounts {
        for f in s.folders(a.id).unwrap_or_default() {
            let label = if several { format!("{} · {}", f.name, a.name) } else { f.name.clone() };
            out.insert(f.id, label);
        }
    }
    out
}

fn ids_filtered(s: &Store, rows: Vec<MsgRow>, search: Option<&str>) -> Result<Vec<MsgRow>> {
    match search.map(str::trim).filter(|q| !q.is_empty()) {
        None => Ok(rows),
        Some(q) => s.list(
            &MessageFilter::Ids(rows.iter().map(|r| r.id).collect()),
            Some(q),
            1000,
        ),
    }
}

pub(crate) fn suggest(email: &str) -> ImapAccountSettings {
    let email = email.trim().to_string();
    let domain = email.rsplit('@').next().unwrap_or("").to_lowercase();
    let (imap, smtp, smtp_port, smtp_sec) = match domain.as_str() {
        "gmail.com" | "googlemail.com" => (
            "imap.gmail.com".into(),
            "smtp.gmail.com".into(),
            465,
            Security::Tls,
        ),
        "outlook.com" | "hotmail.com" | "hotmail.de" | "live.com" | "live.de" | "outlook.de" => (
            "outlook.office365.com".into(),
            "smtp.office365.com".into(),
            587,
            Security::StartTls,
        ),
        "gmx.de" | "gmx.net" | "gmx.at" | "gmx.ch" => (
            "imap.gmx.net".into(),
            "mail.gmx.net".into(),
            587,
            Security::StartTls,
        ),
        "web.de" => (
            "imap.web.de".into(),
            "smtp.web.de".into(),
            587,
            Security::StartTls,
        ),
        "t-online.de" => (
            "secureimap.t-online.de".into(),
            "securesmtp.t-online.de".into(),
            465,
            Security::Tls,
        ),
        "icloud.com" | "me.com" | "mac.com" => (
            "imap.mail.me.com".into(),
            "smtp.mail.me.com".into(),
            587,
            Security::StartTls,
        ),
        "" => (String::new(), String::new(), 587, Security::StartTls),
        d => (
            format!("imap.{d}"),
            format!("smtp.{d}"),
            587,
            Security::StartTls,
        ),
    };
    ImapAccountSettings {
        name: String::new(),
        email: email.clone(),
        imap_host: imap,
        imap_port: 993,
        imap_security: Security::Tls,
        username: email,
        password: String::new(),
        smtp_host: smtp,
        smtp_port,
        smtp_security: smtp_sec,
    }
}

/// „Max Müller · Bau Schmidt GmbH · 0171 2345678“ (leere Teile fallen weg).
fn contact_summary(c: &Contact) -> String {
    let name = if c.name.trim().is_empty() {
        format!("{} {}", c.first_name.trim(), c.last_name.trim()).trim().to_string()
    } else {
        c.name.trim().to_string()
    };
    let mut parts: Vec<String> = vec![];
    for p in [name, c.company.clone(), c.phones.first().cloned().unwrap_or_default()] {
        if !p.trim().is_empty() {
            parts.push(p.trim().to_string());
        }
    }
    if parts.is_empty() {
        parts.extend(c.emails.first().cloned());
    }
    parts.join(" · ")
}

/// Ein schon gespeicherter Entwurf zur selben Antwort/Weiterleitung (gleiche Art, gleiche Ursprungsmail).
fn draft_for(s: &crate::store::Store, draft: &Draft) -> Option<i64> {
    let folders = s.folders(draft.account_id).ok()?;
    for f in folders.into_iter().filter(|f| f.role == FolderRole::Drafts) {
        for row in s.list(&MessageFilter::Folder(f.id), None, 300).ok()? {
            if let Some(d) = drafts::recall(s, &s.message_id_header(row.id), draft.account_id) {
                if d.kind == draft.kind && d.original_id == draft.original_id {
                    return Some(row.id);
                }
            }
        }
    }
    None
}


#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    #[test]
    fn brand_marks_follow_name_address_and_server() {
        assert_eq!(
            brand_for("Google", "a@gmail.com", "imap.gmail.com"),
            "google"
        );
        assert_eq!(brand_for("Firma", "a@firma.de", "imap.strato.de"), "strato");
        assert_eq!(brand_for("Klug", "a@firma.de", "imap.strato.de"), "klug");
        assert_eq!(
            brand_for("Outlook", "a@hotmail.com", "outlook.office365.com"),
            "microsoft"
        );
        assert_eq!(brand_for("Web", "a@web.de", "imap.web.de"), "");
    }

    #[test]
    fn updates_come_only_from_the_configured_server_with_the_right_key() {
        use crate::update::testing::*;
        let (e, dir) = engine();
        assert!(e
            .set_update_setup("http://fremd.example/x".into(), "stabil".into())
            .is_err());
        e.set_update_setup("https://mail.firma.example/updates/".into(), "TEST".into())
            .unwrap();
        let setup = e.update_setup();
        assert_eq!(
            (setup.url.as_str(), setup.channel.as_str()),
            ("https://mail.firma.example/updates", "test")
        );
        // Ohne eingebauten Schlüssel und ohne Server gibt es klare Meldungen statt eines Updates.
        assert!(e
            .find_update("0.1.0", None)
            .unwrap_err()
            .to_string()
            .contains("ohne Update-Schlüssel"));
        e.set_update_setup(String::new(), "stabil".into()).unwrap();
        let (key, public) = keys(3);
        assert!(e
            .find_update("0.1.0", Some(&public))
            .unwrap_err()
            .to_string()
            .contains("kein Update-Server"));

        let installer = b"neue Version".repeat(100);
        let here = crate::update::HERE;
        let release = manifest_for(here, 21, "0.2.0", &installer);
        let mut files = std::collections::HashMap::new();
        files.insert(
            format!("stabil{}.json.sig", here.suffix),
            sign(&key, &release).into_bytes(),
        );
        files.insert(format!("stabil{}.json", here.suffix), release);
        files.insert(installer_name(here, "0.2.0"), installer.clone());
        let base = server(files);
        e.store().set_setting("update_url", &base).unwrap();

        let (url, found) = e.find_update("0.1.0", Some(&public)).unwrap();
        let crate::update::Found::Install(found) = found else {
            panic!("Update erwartet")
        };
        assert_eq!(found.version, "0.2.0");
        assert_eq!(e.store().setting("update_serial").as_deref(), Some("21"));
        let path = crate::update::download(&url, &found, &dir.path().join("updates")).unwrap();
        assert_eq!(std::fs::read(path).unwrap(), installer);
        assert!(matches!(
            e.find_update("0.2.0", Some(&public)).unwrap().1,
            crate::update::Found::UpToDate(_)
        ));
    }

    #[test]
    fn list_counts_match_the_full_list() {
        let (e, _dir) = engine();
        let acc = e.add_demo_account().unwrap();
        let some = e.messages("all-inboxes".into(), None).unwrap();
        e.set_pinned(vec![some[some.len() - 1].id], true).unwrap();
        let folders: Vec<String> = e.sidebar().unwrap().iter().flat_map(|s| s.items.iter().map(|i| i.key.clone())).collect();
        let mut keys = vec!["all-inboxes".to_string(), format!("account:{acc}"), "all-sent".into(), "flagged".into(), "smart:important".into()];
        keys.extend(folders.into_iter().filter(|k| k.starts_with("folder:")));
        for (key, search) in keys.iter().flat_map(|k| [(k.clone(), None), (k.clone(), Some("a".to_string()))]) {
            let rows = e.messages(key.clone(), search.clone()).unwrap();
            let c = e.list_counts(key.clone(), search.clone()).unwrap();
            assert_eq!(c.total as usize, rows.len(), "{key} {search:?}");
            assert_eq!(c.bulk as usize, rows.iter().filter(|r| r.bulk && !r.pinned).count(), "{key} {search:?}");
            assert_eq!(c.pinned as usize, rows.iter().filter(|r| r.pinned).count(), "{key} {search:?}");
            // Der erste Teil ist genau der Anfang der Liste (die App lädt beim Scrollen nach).
            let first = e.messages_first(key.clone(), search.clone(), 3).unwrap();
            assert!(first.len() <= 3);
        }
        let c = e.list_counts("all-inboxes".into(), None).unwrap();
        assert!(c.bulk > 0 && c.pinned > 0, "Beispielkonto hat Newsletter und eine angeheftete Mail: {c:?}");
    }

    #[test]
    fn a_mail_about_an_appointment_offers_to_enter_it() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        let mut asking: Vec<(i64, String)> = Vec::new();
        for m in &inbox {
            if e.message(m.id, false).unwrap().event_hint.is_some() {
                asking.push((m.id, m.subject.clone()));
            }
        }
        // Von den Beispielmails fragt genau eine: die mit dem Wartungstermin.
        assert_eq!(
            asking.iter().map(|(_, s)| s.as_str()).collect::<Vec<_>>(),
            vec!["Re: Wartungstermin Alarmanlage"]
        );
        let id = asking[0].0;
        let hint = e.message(id, false).unwrap().event_hint.unwrap();
        assert_eq!(hint.headline, "Terminanfrage");
        assert!(
            hint.when_label.starts_with("Dienstag, ") && hint.when_label.ends_with("07:00–08:00")
        );
        assert_eq!(hint.draft.title, "Wartungstermin Alarmanlage");

        // Kai, 12.12.2026: mehrere Kalender -> die App fragt, wohin. Link-Abos und ausgeblendete fehlen.
        let second = {
            let s = e.store();
            s.conn.execute("INSERT INTO calendars (source_id, name, color) VALUES (0, 'Zweiter', '#22AA55')", []).unwrap();
            let second = s.conn.last_insert_rowid();
            s.conn.execute("INSERT INTO dav_sources (name, url) VALUES ('Ferien', 'ics:https://example.org/f.ics')", []).unwrap();
            let sub = s.conn.last_insert_rowid();
            s.conn.execute("INSERT INTO calendars (source_id, name, color) VALUES (?1, 'Ferien', '#999999')", [sub]).unwrap();
            s.conn.execute("INSERT INTO calendars (source_id, name, color, visible) VALUES (0, 'Versteckt', '#000000', 0)", []).unwrap();
            second
        };
        let targets = e.event_target_calendars().unwrap();
        assert!(targets[0].is_default);
        let names: Vec<&str> = targets.iter().map(|c| c.name.as_str()).collect();
        assert!(names.contains(&"Zweiter") && !names.contains(&"Ferien") && !names.contains(&"Versteckt"));
        let done = e.enter_event_hint_in(id, second).unwrap();
        assert_eq!(e.edit_event(done.event_id).unwrap().calendar_id, second);
        assert!(done.entered && done.event_id != 0);
        assert_eq!(done.when_label, hint.when_label);
        assert_eq!(
            e.edit_event(done.event_id).unwrap().title,
            "Wartungstermin Alarmanlage"
        );
        // Ein zweiter Klick legt nichts doppelt an.
        assert_eq!(e.enter_event_hint(id).unwrap().event_id, done.event_id);
        // Abwinken: Die Mail fragt nicht mehr.
        e.dismiss_event_hint(id).unwrap();
        assert!(e.message(id, false).unwrap().event_hint.is_none());
    }

    #[test]
    fn an_appointment_mail_offers_the_sender_as_contact() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        let id = inbox.iter().find(|m| m.subject == "Re: Wartungstermin Alarmanlage").unwrap().id;
        let detail = e.message(id, false).unwrap();
        let Some(hint) = detail.contact_hint else {
            // Steht der Absender schon im Adressbuch, wird nicht gefragt.
            assert!(crate::contacts::by_email(&e.store(), &detail.sender_email).unwrap().is_some());
            return;
        };
        assert_eq!(hint.saved_id, 0);
        assert!(hint.vcard.starts_with("BEGIN:VCARD") && hint.vcard.contains(&detail.sender_email.to_lowercase()));
        let saved = e.save_contact_hint(id, hint.contact.clone()).unwrap();
        assert!(saved.saved_id != 0);
        // Bleibt als „gespeichert“ stehen, und jede andere Mail des Absenders fragt nicht mehr.
        assert_eq!(e.message(id, false).unwrap().contact_hint.unwrap().saved_id, saved.saved_id);
        e.dismiss_contact_hint(id).unwrap();
        assert!(e.message(id, false).unwrap().contact_hint.is_none());
    }

    #[test]
    fn google_accounts_are_offered_for_calendar_and_contacts() {
        let (e, _dir) = engine();
        let add = |email: &str, secret: &str| {
            let s = e.store();
            let id = s
                .insert_account(
                    AccountKind::Imap,
                    email,
                    email,
                    "#888888",
                    "imap.test.example",
                    993,
                    Security::Tls,
                    email,
                    "smtp.test.example",
                    465,
                    Security::Tls,
                )
                .unwrap();
            // Eigene hohe Nummern: Unter Windows teilen sich alle Tests einen Schlüsselbund, niedrige
            // Nummern gehören dort auch den Konten anderer Tests.
            let high = 990_400 + id;
            s.conn
                .execute("UPDATE accounts SET id=?2 WHERE id=?1", [id, high])
                .unwrap();
            secrets::set_password(&s, high, secret).unwrap();
            high
        };
        let google = add(
            "kai@test.example",
            &oauth::pack_secret(OAuthProvider::Google, "dauer"),
        );
        let microsoft = add(
            "buero@test.example",
            &oauth::pack_secret(OAuthProvider::Microsoft, "dauer"),
        );
        let plain = add("info@test.example", "geheim");

        let offered: Vec<i64> = e
            .calendar_accounts()
            .unwrap()
            .iter()
            .map(|a| a.id)
            .collect();
        assert_eq!(offered, vec![google]);
        // Andere Konten sagen ehrlich, warum es nicht geht, und legen nichts an.
        let error = e
            .connect_account_calendar(microsoft)
            .unwrap_err()
            .to_string();
        assert!(error.contains("Microsoft 365"), "{error}");
        let error = e.connect_account_calendar(plain).unwrap_err().to_string();
        assert!(error.contains("Benutzername und Passwort"), "{error}");
        assert!(e.dav_connections().unwrap().is_empty());

        // Eine Verbindung über das Konto verschwindet aus dem Angebot und geht mit dem Konto.
        e.store()
            .conn
            .execute(
                "INSERT INTO dav_sources (name, url, username, account_id) VALUES ('Google', 'http://127.0.0.1:9/', 'kai', ?1)",
                [google],
            )
            .unwrap();
        assert!(e.calendar_accounts().unwrap().is_empty());
        assert_eq!(e.dav_connections().unwrap()[0].account_id, google);
        e.remove_account(google).unwrap();
        assert!(e.dav_connections().unwrap().is_empty());
        for id in [microsoft, plain] {
            e.remove_account(id).unwrap();
        }
    }

    #[test]
    fn widget_shows_unread_mails() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let w = e.widget_summary();
        assert!(w.unread > 0);
        assert!(!w.mails.is_empty() && w.mails.len() <= 4);
        assert!(w.mails.iter().all(|m| !m.sender.contains('@')));
        // Die erste Meldung merkt sich nur den Stand, danach kommt erst Neues.
        assert!(e.mails_to_notify().is_empty());
        assert!(e.mails_to_notify().is_empty());
        let b = e.morning_briefing();
        assert!(
            b.is_empty() || (b.starts_with("Guten Morgen.") && b.ends_with("Keine Panik.")),
            "{b}"
        );
    }

    pub(crate) fn engine() -> (Arc<MailEngine>, tempfile::TempDir) {
        let dir = tempfile::tempdir().unwrap();
        (
            MailEngine::open(dir.path().to_string_lossy().into_owned()).unwrap(),
            dir,
        )
    }

    /// Kai 14.12.2026: Weiterleiten einer gerade angekommenen Mail scheiterte mit „Nicht gefunden: Nachricht …“.
    /// Die Lese-Leitung muss neue Mails sofort sehen, auch nachdem Liste, Startseite und Seitenleiste gelesen haben.
    #[test]
    fn reader_sees_a_mail_that_just_arrived() {
        let (e, _d) = engine();
        let acc = e.add_demo_account().unwrap();
        let first = e.messages("all-inboxes".into(), None).unwrap();
        let _ = e.messages_first("all-inboxes".into(), None, 5).unwrap();
        let _ = e.home(false).unwrap();
        let _ = e.sidebar().unwrap();
        let _ = e.loaded(first[0].id).unwrap();
        let id = {
            let s = e.store();
            let inbox = s.folders(acc).unwrap().into_iter().find(|f| f.role == FolderRole::Inbox).unwrap();
            let raw = b"From: Neu <neu@example.com>\r\nTo: me@example.com\r\nSubject: Frisch\r\nMessage-ID: <frisch@example.com>\r\nDate: Mon, 14 Dec 2026 20:04:00 +0100\r\n\r\nHallo".to_vec();
            let parsed = mime::summarize(&raw, chrono::Utc::now().timestamp());
            s.insert_message(acc, inbox.id, &crate::store::NewMessage {
                uid: s.next_local_uid(inbox.id).unwrap(), parsed: &parsed, seen: false, flagged: false,
                answered: false, keywords: &[], raw: Some(&raw),
            }).unwrap()
        };
        let (row, _, _) = e.loaded(id).expect("die Lese-Leitung kennt die neue Mail nicht");
        assert_eq!(row.subject, "Frisch");
        assert!(e.messages("all-inboxes".into(), None).unwrap().iter().any(|m| m.id == id));
    }

    #[test]
    fn forward_many_attaches_each_mail_as_eml() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        let ids: Vec<i64> = rows.iter().take(3).map(|r| r.id).collect();
        let d = e.forward_many(ids.clone()).unwrap();
        assert_eq!(d.attachments.len(), 3);
        assert!(d.subject.starts_with("WG: ") && d.subject.ends_with("(+2)"), "{}", d.subject);
        for a in &d.attachments {
            assert!(a.name.ends_with(".eml"));
            assert!(std::fs::metadata(&a.path).unwrap().len() > 0);
        }
        let mut send = d.clone();
        send.to = "x@example.com".into();
        e.send(send).unwrap();
    }

    /// Kai 14.12.2026: Bekommt die weitergeleitete Mail vor dem Senden eine neue Nummer (Abgleich),
    /// findet der Postausgang sie über die Message-ID wieder, statt „Nicht gefunden“ zu melden.
    #[test]
    fn outbox_finds_the_forwarded_mail_after_it_got_a_new_number() {
        let (e, _d) = engine();
        let acc = e.add_demo_account().unwrap();
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        let orig = rows.iter().find(|r| r.has_attachments).unwrap_or(&rows[0]).id;
        let mut d = e.forward_draft(orig).unwrap();
        d.to = "x@example.com".into();
        if d.attachments.is_empty() {
            d.attachments.push(DraftAttachment { name: "a".into(), path: String::new(), original_index: 0, size_label: String::new() });
        }
        e.set_undo_send_seconds(0).unwrap();
        e.send_with_undo(d).unwrap();
        // Abgleich: die Mail verschwindet und kommt mit neuer Nummer zurück.
        let new_id = {
            let s = e.store();
            let raw = s.raw(orig).unwrap().unwrap();
            let folder = s.folders(acc).unwrap().into_iter().find(|f| f.role == FolderRole::Inbox).unwrap();
            s.delete_messages(&[orig]).unwrap();
            let parsed = mime::summarize(&raw, chrono::Utc::now().timestamp());
            s.insert_message(acc, folder.id, &crate::store::NewMessage {
                uid: s.next_local_uid(folder.id).unwrap(), parsed: &parsed, seen: true, flagged: false,
                answered: false, keywords: &[], raw: Some(&raw),
            }).unwrap()
        };
        assert_ne!(new_id, orig);
        let report = e.send_due();
        assert!(report.failed.is_empty(), "{:?}", report.failed);
        assert_eq!(report.sent.len(), 1);
    }

    #[test]
    fn sidebar_favorites_default_toggle_and_order() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        // Noch nie eingestellt: Gesendet und Entwürfe über alle Konten.
        let keys: Vec<String> = e.sidebar_favorites().unwrap().into_iter().map(|i| i.key).collect();
        assert_eq!(keys, ["all-sent", "all-drafts"]);
        assert_eq!(e.mailbox_title("all-sent".into()), "Gesendet");
        assert_eq!(e.mailbox_title("all-drafts".into()), "Entwürfe");
        assert!(e.messages("all-sent".into(), None).is_ok());
        assert!(e.messages("all-drafts".into(), None).is_ok());
        // Einen Kontoordner dazu, Entwürfe weg.
        let folder = e.sidebar().unwrap().into_iter().find(|s| s.account_id != 0).unwrap()
            .items.into_iter().find(|i| i.icon == SidebarIcon::Folder || i.icon == SidebarIcon::Archive).unwrap();
        e.set_sidebar_favorite(folder.key.clone(), true).unwrap();
        e.set_sidebar_favorite("all-drafts".into(), false).unwrap();
        e.set_sidebar_favorite("flagged".into(), true).unwrap();
        let favs = e.sidebar_favorites().unwrap();
        let keys: Vec<&str> = favs.iter().map(|i| i.key.as_str()).collect();
        assert_eq!(keys, ["all-sent", folder.key.as_str(), "flagged"]);
        assert_eq!(favs[1].depth, 0);
        // Alle weg bleibt leer, statt auf die Vorgabe zurückzuspringen.
        for k in ["all-sent", folder.key.as_str(), "flagged"] {
            e.set_sidebar_favorite(k.into(), false).unwrap();
        }
        assert!(e.sidebar_favorites().unwrap().is_empty());
        // Ein Ordner, den es nicht mehr gibt, fällt still weg.
        e.set_sidebar_favorite("folder:999999".into(), true).unwrap();
        assert!(e.sidebar_favorites().unwrap().is_empty());
        assert!(e.set_sidebar_favorite("all-inboxes".into(), true).is_err());
    }

    #[test]
    fn pgp_keys_are_created_exported_and_imported() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let account = e.accounts().unwrap()[0].clone();
        assert_eq!(e.pgp_own_key(account.id).unwrap(), None);
        assert!(e.pgp_secret_text(account.id).is_err());

        let own = e.pgp_create_key(account.id).unwrap();
        assert!(own.own);
        assert_eq!(own.account_id, account.id);
        assert_eq!(own.emails, vec![account.email.to_lowercase()]);
        assert_eq!(own.fingerprint.len(), 40);
        assert_eq!(own.fingerprint_pretty.split(' ').count(), 10);
        assert!(
            e.pgp_create_key(account.id).is_err(),
            "kein zweiter Schlüssel"
        );
        let public = e.pgp_public_text(own.fingerprint.clone()).unwrap();
        assert!(public.contains("PUBLIC KEY BLOCK"));
        let secret = e.pgp_secret_text(account.id).unwrap();
        assert!(secret.contains("PRIVATE KEY BLOCK"));

        // Schlüssel einer Kundin aufnehmen.
        let anna =
            crate::pgp::generate("Anna Schmidt", "Anna.Schmidt@bau-schmidt.example").unwrap();
        assert!(e.pgp_import_public(anna.secret.clone()).is_err());
        assert!(e.pgp_import_public("Unsinn".into()).is_err());
        let key = e.pgp_import_public(anna.public.clone()).unwrap();
        assert!(!key.own);
        assert_eq!(
            key.user_id,
            "Anna Schmidt <Anna.Schmidt@bau-schmidt.example>"
        );
        e.pgp_import_public(anna.public.clone()).unwrap();
        let all = e.pgp_keys().unwrap();
        assert_eq!(all.len(), 2);
        assert!(all[0].own, "der eigene Schlüssel steht oben");
        assert_eq!(
            e.pgp_missing_keys(vec![
                "anna.schmidt@BAU-schmidt.example".into(),
                " neu@fremd.example ".into(),
                account.email.clone()
            ])
            .unwrap(),
            vec!["neu@fremd.example"]
        );

        // Entfernen und aus der Sicherung zurückholen.
        e.pgp_remove_key(own.fingerprint.clone()).unwrap();
        assert_eq!(e.pgp_own_key(account.id).unwrap(), None);
        assert!(e.pgp_secret_text(account.id).is_err());
        assert!(
            e.pgp_import_secret(account.id, anna.secret).is_err(),
            "fremder Schlüssel"
        );
        let back = e.pgp_import_secret(account.id, secret).unwrap();
        assert_eq!(back.fingerprint, own.fingerprint);
        assert!(back.own);
        e.pgp_remove_key(key.fingerprint).unwrap();
        assert_eq!(e.pgp_keys().unwrap().len(), 1);
    }

    #[test]
    fn encrypted_mail_opens_with_the_account_key() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let account = e.accounts().unwrap()[0].clone();
        let mail = e.messages("all-inboxes".into(), None).unwrap()[0].clone();
        assert_eq!(
            e.message(mail.id, false).unwrap().protection,
            Protection::default()
        );

        let own = e.pgp_create_key(account.id).unwrap();
        let anna = crate::pgp::generate("Anna Schmidt", "anna@bau-schmidt.example").unwrap();
        let inner = "Content-Type: multipart/mixed; boundary=\"x\"\r\n\r\n--x\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nStreng vertraulich: Tor 3\r\n--x\r\nContent-Type: application/pdf; name=\"plan.pdf\"\r\nContent-Disposition: attachment; filename=\"plan.pdf\"\r\nContent-Transfer-Encoding: base64\r\n\r\nJVBERi0=\r\n--x--\r\n";
        let sealed = crate::pgp::seal(
            &[e.pgp_public_text(own.fingerprint).unwrap()],
            Some(&anna.secret),
            inner.as_bytes(),
        )
        .unwrap();
        let raw = format!(
            "From: Anna <anna@bau-schmidt.example>\r\nTo: {}\r\nSubject: Zugang\r\nMIME-Version: 1.0\r\nContent-Type: multipart/encrypted; protocol=\"application/pgp-encrypted\"; boundary=\"enc\"\r\n\r\n--enc\r\nContent-Type: application/pgp-encrypted\r\n\r\nVersion: 1\r\n--enc\r\nContent-Type: application/octet-stream\r\n\r\n{sealed}\r\n--enc--\r\n",
            account.email
        );
        e.store().set_raw(mail.id, raw.as_bytes()).unwrap();

        // Der Schlüssel der Absenderin fehlt noch: lesbar, Unterschrift offen.
        let detail = e.message(mail.id, false).unwrap();
        assert!(detail.plain_text.contains("Streng vertraulich: Tor 3"));
        assert_eq!(detail.attachments.len(), 1);
        assert!(
            detail.protection.encrypted && detail.protection.readable && detail.protection.signed
        );
        assert_eq!(detail.protection.signer, "");
        assert!(detail
            .protection
            .note
            .contains("Schlüssel des Absenders fehlt"));
        assert_eq!(e.attachment(mail.id, 0).unwrap().name, "plan.pdf");
        // Auf der Platte bleibt die Mail verschlüsselt.
        let stored = e.store().raw(mail.id).unwrap().unwrap();
        assert!(!String::from_utf8_lossy(&stored).contains("Tor 3"));

        e.pgp_import_public(anna.public).unwrap();
        let detail = e.message(mail.id, false).unwrap();
        assert_eq!(
            detail.protection.signer,
            "Anna Schmidt <anna@bau-schmidt.example>"
        );
        assert!(detail.protection.note.contains("ist gültig"));

        // Die Beispiel-Mail fürs Demo-Postfach: verschlüsselt, unterschrieben, sofort lesbar.
        let example = e.pgp_example_mail(account.id).unwrap();
        let detail = e.message(example, false).unwrap();
        assert!(detail
            .plain_text
            .contains("verschlüsselt und unterschrieben"));
        assert_eq!(
            detail.protection.signer,
            "Mail42 Beispiel <beispiel@mail42.example>"
        );
        let row = e
            .messages("all-inboxes".into(), None)
            .unwrap()
            .into_iter()
            .find(|m| m.id == example)
            .unwrap();
        assert_eq!(row.preview, "Verschlüsselte Mail");
        e.pgp_example_mail(account.id).unwrap();
        assert_eq!(
            e.pgp_keys().unwrap().len(),
            3,
            "eigener, Anna, ein Beispiel"
        );

        // Ohne eigenen Schlüssel sagt Mail42 klar, woran es liegt.
        let own = e.pgp_own_key(account.id).unwrap().unwrap();
        e.pgp_remove_key(own.fingerprint).unwrap();
        let detail = e.message(mail.id, false).unwrap();
        assert!(detail.protection.encrypted && !detail.protection.readable);
        assert!(detail.protection.note.contains("kein eigener Schlüssel"));
    }

    #[test]
    fn delete_archive_move_and_undo() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let items = e.sidebar().unwrap()[1].items.clone();
        let key = |title: &str| items.iter().find(|i| i.title == title).unwrap().key.clone();
        let ids = |k: &str| -> Vec<i64> {
            e.messages(k.to_string(), None)
                .unwrap()
                .iter()
                .map(|m| m.id)
                .collect()
        };
        let inbox = key("Posteingang");
        let trash = key("Papierkorb");
        let before = ids(&inbox);
        let trash_before = ids(&trash).len();
        assert!(before.len() >= 4);

        // Zwei Mails löschen: sofort weg aus dem Eingang, im Papierkorb sichtbar.
        let gone = vec![before[0], before[1]];
        let out = e.delete_messages(gone.clone()).unwrap();
        assert_eq!(out.ids, gone);
        assert_eq!(out.message, "2 Mails gelöscht");
        assert!(out.undo_seconds > 0);
        assert_eq!(ids(&inbox).len(), before.len() - 2);
        assert_eq!(ids(&trash).len(), trash_before + 2);

        // Innerhalb der Bedenkzeit wird nichts endgültig; Rückgängig stellt alles wieder her.
        e.push_changes();
        assert_eq!(e.undo_move(gone.clone()).unwrap(), 2);
        assert_eq!(ids(&inbox), before);
        assert_eq!(ids(&trash).len(), trash_before);
        assert_eq!(e.undo_move(gone.clone()).unwrap(), 0);

        // Löschen und abschließen: bleibt im Papierkorb, Rückgängig gibt es dann nicht mehr.
        e.delete_messages(vec![before[0]]).unwrap();
        assert!(e.flush_changes().errors.is_empty());
        assert_eq!(e.undo_move(vec![before[0]]).unwrap(), 0);
        assert!(ids(&trash).contains(&before[0]));
        assert!(e.message(before[0], false).is_ok());

        // Im Papierkorb löschen heißt endgültig; bis zum Abschluss noch rücknehmbar.
        let out = e.delete_messages(vec![before[0]]).unwrap();
        assert_eq!(out.message, "1 Mail endgültig gelöscht");
        assert!(!ids(&trash).contains(&before[0]));
        assert_eq!(e.undo_move(vec![before[0]]).unwrap(), 1);
        assert!(ids(&trash).contains(&before[0]));
        e.delete_messages(vec![before[0]]).unwrap();
        e.flush_changes();
        assert!(e.message(before[0], false).is_err());

        // Archivieren und in einen Ordner verschieben.
        let out = e.archive_messages(vec![before[1]]).unwrap();
        assert_eq!(out.message, "1 Mail archiviert");
        assert!(ids(&key("Archiv")).contains(&before[1]));
        let targets = e.move_targets(before[2]).unwrap();
        assert!(targets.iter().all(|t| t.key != inbox));
        let projekte = key("Projekte");
        assert!(targets.iter().any(|t| t.key == projekte));
        let out = e
            .move_messages(vec![before[2], before[1]], projekte.clone())
            .unwrap();
        assert_eq!(out.message, "2 Mails nach „Projekte“ verschoben");
        e.flush_changes();
        let moved = ids(&projekte);
        assert!(moved.contains(&before[1]) && moved.contains(&before[2]));
        assert!(!ids(&key("Archiv")).contains(&before[1]));
        // Zurück in den Eingang geht auch.
        e.move_messages(vec![before[2]], inbox.clone()).unwrap();
        assert!(ids(&inbox).contains(&before[2]));

        // Mehrere auf einmal als gelesen / markiert.
        let rest = ids(&inbox);
        e.set_read_many(rest.clone(), false).unwrap();
        e.set_flagged_many(rest.clone(), true).unwrap();
        let rows = e.messages(inbox.clone(), None).unwrap();
        assert!(rows.iter().all(|m| m.unread && m.flagged));
        // Unbekannte Nummern stören nicht.
        assert!(e.delete_messages(vec![-5, 999_999]).unwrap().ids.is_empty());
    }

    #[test]
    fn write_reply_forward_in_demo_mailbox() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        e.save_settings(AppSettings {
            signature: "Viele Grüße\nKai".into(),
            ..e.settings()
        })
        .unwrap();
        let items = e.sidebar().unwrap()[1].items.clone();
        let key = |title: &str| items.iter().find(|i| i.title == title).unwrap().key.clone();
        let inbox = e.messages(key("Posteingang"), None).unwrap();
        let first = &inbox[0];
        assert!(!first.answered);

        let fresh = e.new_draft(0).unwrap();
        assert_eq!(fresh.kind, DraftKind::New);
        assert_eq!(fresh.body, "\n\nViele Grüße\nKai");

        let mut reply = e.reply_draft(first.id, false).unwrap();
        assert!(reply.to.contains(&first.sender_email), "{}", reply.to);
        assert_eq!(reply.subject, format!("AW: {}", first.subject));
        assert!(
            reply.history_label.contains("schrieb am"),
            "{}",
            reply.history_label
        );
        assert!(!reply.history_text.is_empty());
        reply.body = format!("Danke, passt.{}", reply.body);
        let sent_before = e.messages(key("Gesendet"), None).unwrap().len();
        let out = e.send(reply).unwrap();
        assert!(!out.warning.is_empty()); // Demo verschickt nichts wirklich
        let sent = e.messages(key("Gesendet"), None).unwrap();
        assert_eq!(sent.len(), sent_before + 1);
        let copy = sent.iter().find(|m| m.subject.starts_with("AW: ")).unwrap();
        let detail = e.message(copy.id, false).unwrap();
        assert!(detail.plain_text.starts_with("Danke, passt."));
        assert!(detail.plain_text.contains("Ursprüngliche Nachricht"));
        assert!(detail.html_document.contains("<b>Von:</b>"));
        assert!(e.messages(key("Posteingang"), None).unwrap()[0].answered);

        // Weiterleiten nimmt die Anhänge mit, einzelne lassen sich vorher entfernen.
        let with_file = inbox.iter().find(|m| m.has_attachments).unwrap();
        let mut forward = e.forward_draft(with_file.id).unwrap();
        assert!(forward.subject.starts_with("WG: "));
        assert!(forward.to.is_empty());
        assert!(!forward.attachments.is_empty());
        let names: Vec<String> = forward.attachments.iter().map(|a| a.name.clone()).collect();
        forward.to = "Jonas Weber <jonas@weber.example>; nochwer@x.example".into();
        e.send(forward).unwrap();
        let sent = e.messages(key("Gesendet"), None).unwrap();
        let copy = sent.iter().find(|m| m.subject.starts_with("WG: ")).unwrap();
        let detail = e.message(copy.id, false).unwrap();
        let got: Vec<String> = detail.attachments.iter().map(|a| a.name.clone()).collect();
        assert_eq!(got, names);
        assert_eq!(detail.to.len(), 2);

        // Falsche Adresse: verständlicher Fehler, nichts wird abgelegt.
        let mut bad = e.new_draft(0).unwrap();
        bad.to = "anna".into();
        match e.send(bad) {
            Err(Mail42Error::InvalidInput(t)) => assert!(t.contains("anna"), "{t}"),
            other => panic!("Fehler erwartet, bekam {other:?}"),
        }
        assert!(!e.suggest_contacts("schmidt".into()).is_empty());
        assert!(e.suggest_contacts("".into()).is_empty());
    }

    #[test]
    fn folders_are_suggested_from_what_is_already_filed() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let all = e.suggest_folders().unwrap();
        // Thomas Weber hat schon zwei Mails im Projektordner, seine neue Einladung gehört dazu.
        let weber = all.iter().find(|s| s.sender == "Thomas Weber").unwrap();
        assert_eq!(weber.folder_name, "Kita Nord");
        assert_eq!(weber.reason, "2 Mails von Thomas Weber liegen schon dort");
        // Für Absender ohne Vorgeschichte gibt es keinen Vorschlag.
        assert!(all.iter().all(|s| s.sender != "Anna Schmidt"));

        let inbox_before = e.messages("all-inboxes".into(), None).unwrap().len();
        let moves: Vec<FolderMove> = all
            .iter()
            .map(|s| FolderMove {
                message_id: s.message_id,
                folder_key: s.folder_key.clone(),
            })
            .collect();
        let out = e.apply_moves(moves).unwrap();
        assert_eq!(out.ids.len(), all.len());
        assert_eq!(
            e.messages("all-inboxes".into(), None).unwrap().len(),
            inbox_before - all.len()
        );
        // Zurücknehmen geht wie bei jedem Verschieben.
        assert_eq!(e.undo_move(out.ids).unwrap() as usize, all.len());
        assert_eq!(
            e.messages("all-inboxes".into(), None).unwrap().len(),
            inbox_before
        );
        assert!(e.apply_moves(vec![]).unwrap().ids.is_empty());
    }

    #[test]
    fn subfolders_hang_under_inbox_and_ui_state_is_kept() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let items = e.sidebar().unwrap()[1].items.clone();
        let key = |title: &str| items.iter().find(|i| i.title == title).unwrap().key.clone();
        let parent = |title: &str| {
            items
                .iter()
                .find(|i| i.title == title)
                .unwrap()
                .parent_key
                .clone()
        };
        assert_eq!(parent("Posteingang"), "");
        assert_eq!(parent("Gesendet"), "");
        assert_eq!(parent("Papierkorb"), "");
        assert_eq!(parent("Projekte"), key("Posteingang"));
        assert_eq!(parent("Kita Nord"), key("Projekte"));
        // Eltern stehen immer vor ihren Kindern.
        let pos = |title: &str| items.iter().position(|i| i.title == title).unwrap();
        assert!(pos("Posteingang") < pos("Projekte") && pos("Projekte") < pos("Kita Nord"));

        assert_eq!(e.ui_state("list_width".into()), "");
        e.set_ui_state("list_width".into(), "412".into()).unwrap();
        assert_eq!(e.ui_state("list_width".into()), "412");
        // Der Merkzettel der Oberfläche kommt den Einstellungen nicht in die Quere.
        assert_eq!(e.settings(), AppSettings::default());
    }

    #[test]
    fn list_is_grouped_and_ai_sorting_puts_needs_you_first() {
        let (e, _d) = engine();
        // Hier geht es um die Liste nach Datum; der Fokus-Posteingang hat seinen eigenen Test.
        e.set_ui_state("focus".into(), "0".into()).unwrap();
        e.add_demo_account().unwrap();
        unflag_demo(&e); // markierte Mails stünden sonst als angeheftet oben
        // Ohne KI: Gruppen nach Datum, neueste zuerst, jede Gruppe zusammenhängend.
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        assert!(rows.iter().all(|r| !r.section.is_empty()));
        assert_eq!(rows[0].section, "Heute");
        let mut seen = vec![];
        for r in &rows {
            if seen.last() != Some(&r.section) {
                assert!(!seen.contains(&r.section), "Gruppe {} zerrissen", r.section);
                seen.push(r.section.clone());
            }
        }
        assert!(rows.iter().any(|r| r.important));

        // Mit KI-Sortierung: erst „Braucht dich“, dann „Alles andere“, sonst nichts.
        let mut s = e.settings();
        s.ai_enabled = true;
        e.save_settings(s).unwrap();
        let sorted = e.messages("all-inboxes".into(), None).unwrap();
        assert_eq!(sorted.len(), rows.len());
        assert_eq!(sorted[0].section, "Braucht dich");
        let first_other = sorted
            .iter()
            .position(|r| r.section == "Alles andere")
            .unwrap();
        assert!(sorted[first_other..]
            .iter()
            .all(|r| r.section == "Alles andere"));
        // Die Suche sortiert nie um.
        let found = e.messages("all-inboxes".into(), Some("a".into())).unwrap();
        assert!(found.iter().all(|r| r.section != "Braucht dich"));
    }

    #[test]
    fn categories_and_waiting_show_up_in_sidebar_and_home() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let sidebar = e.sidebar().unwrap();
        let first: Vec<&str> = sidebar[0].items.iter().map(|i| i.key.as_str()).collect();
        assert_eq!(
            first,
            [
                "home",
                "all-inboxes",
                "flagged",
                "smart:waiting",
                "attachments",
                "calendar",
                "contacts",
            ]
        );
        let cats = sidebar.last().unwrap();
        assert_eq!(cats.title, "Kategorien");
        let kunde = cats.items.iter().find(|i| i.title == "Kunde").unwrap();
        assert!(kunde.color.starts_with('#'));
        let in_cat = e.messages(kunde.key.clone(), None).unwrap();
        assert!(!in_cat.is_empty());
        assert!(in_cat
            .iter()
            .all(|r| r.categories.iter().any(|c| c.name == "Kunde")));
        assert_eq!(e.mailbox_title(kunde.key.clone()), "Kunde");

        let home = e.home(false).unwrap();
        assert!(!home.brief.is_empty());
        let focus = &home.widgets[0];
        assert_eq!(
            e.messages(focus.mailbox_key.clone(), None).unwrap().len() as u32,
            focus.count
        );
        assert!(focus.cards.len() <= 6);
        assert_eq!(home.widgets.len(), 10);
        assert!(home.widgets.iter().any(|w| w.kind == "calendar"));
        assert!(home.widgets.iter().any(|w| w.kind == "news"));
        assert_eq!(home.available.len(), 2);
        assert!(!focus.faces.is_empty() && !focus.people.is_empty());
        e.set_home_tile_image("drafts".into(), "C:\\Bilder\\stift.png".into())
            .unwrap();
        assert!(e
            .set_home_tile_image("gibt-es-nicht".into(), "x".into())
            .is_err());
        let home = e.home(false).unwrap();
        let drafts = home.widgets.iter().find(|w| w.kind == "drafts").unwrap();
        assert_eq!(drafts.image, "C:\\Bilder\\stift.png");
        assert!(drafts.mailbox_key.starts_with("folder:"));
        assert!(home.chips.iter().any(|c| c.title == "Kunde" && c.count > 0));
        assert_eq!(e.intro().answer, "42");
    }

    #[test]
    fn inviting_updating_and_cancelling_writes_to_the_attendees() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let sidebar = e.sidebar().unwrap();
        let sent_key = sidebar
            .iter()
            .flat_map(|s| s.items.iter())
            .find(|i| i.title == "Gesendet")
            .unwrap()
            .key
            .clone();
        let mails = |prefix: &str| -> Vec<String> {
            // Erst die Liste holen, dann den Speicher sperren: beides zugleich würde sich gegenseitig blockieren.
            let list = e.messages(sent_key.clone(), None).unwrap();
            let s = e.store();
            list.into_iter()
                .filter(|m| m.subject.starts_with(prefix))
                .map(|m| {
                    // Kopfzeilen der Mail und dahinter der entschlüsselte Kalenderteil.
                    let raw = s.raw(m.id).unwrap().unwrap();
                    let head = String::from_utf8_lossy(&raw).into_owned();
                    let ics = crate::calendar::invite_text(&raw).unwrap_or_default();
                    format!("{head}\n{}", ics.replace("\r\n ", ""))
                })
                .collect()
        };
        let person = |email: &str| Attendee {
            name: String::new(),
            email: email.into(),
            status: String::new(),
            status_label: String::new(),
        };

        let mut draft = e.new_event(0).unwrap();
        draft.title = "Abnahme Videoanlage".into();
        draft.location = "Autohaus Berger".into();
        draft.attendees = vec![
            person("Anna Schmidt <Anna@Bau-Schmidt.example>"),
            person("t.weber@example.org"),
            person("anna@bau-schmidt.example"),
        ];
        let bad = EventDraft {
            attendees: vec![person("kein at")],
            ..draft.clone()
        };
        assert!(e.save_event_and_invite(bad).is_err());
        let out = e.save_event_and_invite(draft.clone()).unwrap();
        assert_eq!(out.message, "Gespeichert, 2 Personen benachrichtigt");
        assert!(out.warning.contains("Demo"));
        let first = mails("Einladung: Abnahme Videoanlage");
        assert_eq!(first.len(), 1);
        assert!(first[0].contains("method=REQUEST"));
        assert!(first[0].contains("METHOD:REQUEST"));
        assert!(first[0].contains("ORGANIZER"));
        assert!(
            first[0].contains("PARTSTAT=NEEDS-ACTION;RSVP=TRUE:mailto:anna@bau-schmidt.example")
        );
        assert!(first[0].contains("mailto:t.weber@example.org"));
        assert!(
            !first[0].contains("VALARM"),
            "die eigene Erinnerung geht nicht mit"
        );

        let id = crate::calendar::find_uid(
            &e.store(),
            &crate::calendar::parse_ics(&first[0][first[0].find("BEGIN:VCALENDAR").unwrap()..])
                .events[0]
                .uid,
        )
        .unwrap()
        .unwrap()
        .id;
        let mut again = e.edit_event(id).unwrap();
        assert!(again.can_invite);
        assert_eq!(again.attendees.len(), 2);
        assert_eq!(again.attendees[0].name, "Anna Schmidt");
        assert_eq!(again.attendees[0].status_label, "Noch keine Antwort");

        // Anna sagt zu: Das steht danach im Termin.
        let mut reply = crate::calendar::get(&e.store(), id).unwrap().ev;
        reply.attendees = vec![crate::calendar::Person {
            name: String::new(),
            email: "anna@bau-schmidt.example".into(),
            status: "ACCEPTED".into(),
        }];
        assert!(crate::calendar::apply_reply(&e.store(), &reply).unwrap());
        assert!(!crate::calendar::apply_reply(&e.store(), &reply).unwrap());
        assert_eq!(
            e.edit_event(id).unwrap().attendees[0].status_label,
            "Zugesagt"
        );

        // Nur die Erinnerung ändern: Niemand bekommt Post.
        again = e.edit_event(id).unwrap();
        again.reminder_minutes = 60;
        assert_eq!(
            e.save_event_and_invite(again.clone()).unwrap().message,
            "Gespeichert"
        );
        // Eine Stunde später, Thomas raus, Jonas dazu: Aktualisierung, Absage, Einladung.
        again = e.edit_event(id).unwrap();
        again.start += 3600;
        again.end += 3600;
        again.attendees.retain(|a| a.email != "t.weber@example.org");
        again.attendees.push(person("jonas@example.org"));
        let out = e.save_event_and_invite(again).unwrap();
        assert_eq!(out.message, "Gespeichert, 3 Personen benachrichtigt");
        let update = mails("Aktualisiert: Abnahme");
        assert_eq!(update.len(), 1);
        assert!(
            update[0].contains("mailto:anna@bau-schmidt.example")
                && update[0].contains("PARTSTAT=ACCEPTED")
        );
        let cancel = mails("Abgesagt: Abnahme");
        assert_eq!(cancel.len(), 1);
        assert!(cancel[0].contains("METHOD:CANCEL") && cancel[0].contains("STATUS:CANCELLED"));
        assert!(cancel[0].contains("mailto:t.weber@example.org") && !cancel[0].contains("jonas@"));
        assert_eq!(mails("Einladung: Abnahme").len(), 2);

        // Löschen sagt allen ab.
        let out = e.delete_event_and_cancel(id).unwrap();
        assert_eq!(out.message, "Gelöscht, Absage an 2 Personen gesendet");
        assert_eq!(mails("Abgesagt: Abnahme").len(), 2);
        assert!(e.edit_event(id).is_err());

        // Eine Serie mit Teilnehmern: Ein einzeln geänderter Termin geht als Aktualisierung nur für
        // dieses Vorkommen raus, ein einzeln gelöschter als Absage nur dafür.
        let mut weekly = e.new_event(0).unwrap();
        weekly.title = "Wochenrunde".into();
        weekly.repeat = RepeatRule::Weekly;
        weekly.attendees = vec![person("anna@bau-schmidt.example")];
        let (begin, week) = (weekly.start, 7 * 86_400);
        e.save_event_and_invite(weekly).unwrap();
        let invite = mails("Einladung: Wochenrunde");
        assert!(invite[0].contains("RRULE:FREQ=WEEKLY") && !invite[0].contains("RECURRENCE-ID"));
        let series = crate::calendar::find_uid(
            &e.store(),
            &crate::calendar::parse_ics(&invite[0][invite[0].find("BEGIN:VCALENDAR").unwrap()..])
                .events[0]
                .uid,
        )
        .unwrap()
        .unwrap();
        // Unverändert gespeichert: niemand bekommt Post.
        let same = e.edit_occurrence(series.id, begin + week).unwrap();
        assert_eq!(
            e.save_event_and_invite(same).unwrap().message,
            "Gespeichert"
        );
        let mut moved = e.edit_occurrence(series.id, begin + 2 * week).unwrap();
        moved.location = "Besprechungsraum 2".into();
        moved.start += 3600;
        moved.end += 3600;
        let out = e.save_event_and_invite(moved).unwrap();
        assert_eq!(out.message, "Gespeichert, 1 Person benachrichtigt");
        let update = mails("Aktualisiert: Wochenrunde");
        assert_eq!(update.len(), 1);
        assert!(update[0].contains("einzelnen Termin der Serie"));
        assert!(update[0].contains("METHOD:REQUEST") && update[0].contains("RECURRENCE-ID"));
        assert!(update[0].contains(&format!("UID:{}\r\n", series.ev.uid)));
        assert!(!update[0].contains("RRULE") && update[0].contains("Besprechungsraum 2"));
        // Einen weiteren Termin der Serie löschen: Absage nur für diesen.
        let out = e
            .delete_occurrence_and_cancel(series.id, begin + 3 * week)
            .unwrap();
        assert_eq!(out.message, "Gelöscht, Absage an 1 Person gesendet");
        let cancel = mails("Abgesagt: Wochenrunde");
        assert_eq!(cancel.len(), 1);
        assert!(cancel[0].contains("METHOD:CANCEL") && cancel[0].contains("RECURRENCE-ID"));
        assert!(!cancel[0].contains("RRULE"));
        // Die Serie selbst steht noch.
        assert!(e.edit_series(series.id).is_ok());

        // Verschieben mit der Maus: Ein Termin der Serie wandert allein, die Teilnehmer erfahren es.
        let out = e
            .move_event(
                series.id,
                begin + 4 * week,
                begin + 4 * week + 86_400 + 1800,
            )
            .unwrap();
        assert_eq!(out.message, "Gespeichert, 1 Person benachrichtigt");
        assert_eq!(mails("Aktualisiert: Wochenrunde").len(), 2);
        assert_eq!(e.edit_series(series.id).unwrap().start, begin);
        // Nach Titel suchen: An manchen Wochentagen liegt dort auch ein Beispieltermin (Team-Runde).
        let moved = e
            .calendar_week(begin + 4 * week + 86_400, 1)
            .unwrap()
            .days
            .remove(0)
            .timed
            .into_iter()
            .find(|t| t.event.title == "Wochenrunde")
            .unwrap()
            .event;
        assert_eq!(moved.start, begin + 4 * week + 86_400 + 1800);
        assert_eq!(moved.end - moved.start, 3600);
        // Der schon verschobene Termin lässt sich noch einmal verschieben.
        e.move_event(moved.id, moved.start, moved.start + 3600)
            .unwrap();
        assert_eq!(mails("Aktualisiert: Wochenrunde").len(), 3);

        // Ohne Teilnehmer bleibt alles still.
        let mut alone = e.new_event(0).unwrap();
        alone.title = "Allein".into();
        assert_eq!(
            e.save_event_and_invite(alone).unwrap().message,
            "Gespeichert"
        );
        let alone = e
            .calendar_agenda(10)
            .unwrap()
            .into_iter()
            .flat_map(|d| d.events)
            .find(|x| x.title == "Allein")
            .unwrap();
        let out = e
            .move_event(alone.id, alone.start, alone.start + 2 * 86_400)
            .unwrap();
        assert_eq!(out.message, "Gespeichert");
        let after = e.edit_event(alone.id).unwrap();
        assert_eq!(after.start, alone.start + 2 * 86_400);
        assert_eq!(after.end - after.start, alone.end - alone.start);
    }

    #[test]
    fn older_database_is_upgraded_without_losing_data() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().to_string_lossy().into_owned();
        {
            let e = MailEngine::open(path.clone()).unwrap();
            e.add_demo_account().unwrap();
        }
        // Stand der ersten Testversion nachstellen: Spalten fehlen, Version 0.
        {
            let conn = rusqlite::Connection::open(dir.path().join("mail42.sqlite")).unwrap();
            conn.execute_batch(
                "DROP INDEX IF EXISTS messages_unseen_folder; -- gab es damals noch nicht
                 ALTER TABLE folders DROP COLUMN delim;
                 ALTER TABLE messages DROP COLUMN orig_folder;
                 ALTER TABLE messages DROP COLUMN orig_uid;
                 ALTER TABLE messages DROP COLUMN expunge;
                 ALTER TABLE messages DROP COLUMN moved_at;
                 ALTER TABLE accounts DROP COLUMN label;
                 ALTER TABLE accounts DROP COLUMN logo;
                 ALTER TABLE messages DROP COLUMN refs;
                 UPDATE messages SET raw=(SELECT raw FROM bodies WHERE message_id=messages.id);
                 DROP TABLE bodies;
                 PRAGMA user_version = 0;",
            )
            .unwrap();
        }
        let e = MailEngine::open(path.clone()).unwrap();
        assert_eq!(e.messages("all-inboxes".into(), None).unwrap().len(), 10);
        let items = e.sidebar().unwrap()[1].items.clone();
        let projekte = items.iter().find(|i| i.title == "Projekte").unwrap();
        let kita = items.iter().find(|i| i.title == "Kita Nord").unwrap();
        assert_eq!(kita.parent_key, projekte.key);
        // Zweites Öffnen darf die Stufe nicht noch einmal ausführen.
        drop(e);
        MailEngine::open(path).unwrap();
        // Worauf schon geladene Mails antworten, wird beim Aufrüsten nachgetragen.
        let conn = rusqlite::Connection::open(dir.path().join("mail42.sqlite")).unwrap();
        let refs: String = conn
            .query_row(
                "SELECT refs FROM messages WHERE subject LIKE 'Re: Wartungstermin%'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(refs, "wartung-1@mail42.example");
        // Der Inhalt liegt danach in einer eigenen Tabelle, nicht mehr mitten in jeder Zeile.
        let (left, moved): (i64, i64) = conn
            .query_row(
                "SELECT (SELECT COUNT(*) FROM messages WHERE raw IS NOT NULL), (SELECT COUNT(*) FROM bodies)",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!(left, 0);
        assert!(moved >= 10, "{moved}");
    }

    #[test]
    fn newsletter_can_be_unsubscribed() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        let news = inbox
            .iter()
            .find(|m| m.sender == "Sicherheitstechnik aktuell")
            .unwrap();
        let plain = inbox.iter().find(|m| m.sender == "Anna Schmidt").unwrap();
        assert_eq!(
            e.message(plain.id, false).unwrap().unsubscribe,
            UnsubscribeWay::None
        );
        assert!(e.unsubscribe(plain.id).is_err());
        assert_eq!(
            e.message(news.id, false).unwrap().unsubscribe,
            UnsubscribeWay::Mail
        );

        let sent_before = e
            .messages("everything".into(), Some("unsubscribe".into()))
            .unwrap()
            .len();
        let outcome = e.unsubscribe(news.id).unwrap();
        assert!(outcome.message.contains("Sicherheitstechnik aktuell"));
        assert!(outcome.open_url.is_empty());
        // Die Abmelde-Mail liegt in „Gesendet“, und die Mail zeigt, dass abgemeldet wurde.
        let sent_after = e
            .messages("everything".into(), Some("unsubscribe".into()))
            .unwrap()
            .len();
        assert_eq!(sent_after, sent_before + 1);
        assert_eq!(
            e.message(news.id, false).unwrap().unsubscribe,
            UnsubscribeWay::Done
        );
    }

    #[test]
    fn attachments_are_listed_and_searchable() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let all = e.attachment_overview(None).unwrap();
        let pdf = all
            .iter()
            .find(|a| a.kind == "pdf")
            .expect("PDF aus dem Demo-Postfach");
        assert!(pdf.name.ends_with(".pdf"));
        assert!(!pdf.sender.is_empty() && !pdf.size_label.is_empty());
        // Der Eintrag führt zum richtigen Anhang der richtigen Mail.
        let data = e.attachment(pdf.message_id, pdf.index).unwrap();
        assert_eq!(data.name, pdf.name);
        assert!(data.data.starts_with(b"%PDF"));
        // Suche nach Absender oder Dateiname.
        let hits = e.attachment_overview(Some("großhandel".into())).unwrap();
        assert!(!hits.is_empty() && hits.iter().all(|a| a.sender.contains("Großhandel")));
        assert!(e
            .attachment_overview(Some("gibtesnicht".into()))
            .unwrap()
            .is_empty());
    }

    #[test]
    fn demo_account_fills_everything() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        unflag_demo(&e); // markierte Mails stünden sonst als angeheftet oben
        e.add_demo_account().unwrap(); // nur einmal
        assert_eq!(e.accounts().unwrap().len(), 1);

        let sidebar = e.sidebar().unwrap();
        assert_eq!(sidebar.len(), 3); // Allgemein, Demo-Konto, Kategorien
        assert!(sidebar[1].items.iter().any(|i| i.title == "Posteingang"));
        assert!(sidebar[1]
            .items
            .iter()
            .any(|i| i.title == "Kita Nord" && i.depth == 1));

        e.set_ui_state("focus".into(), "0".into()).unwrap(); // reine Datumsfolge prüfen
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        assert_eq!(inbox.len(), 10);
        assert!(inbox.windows(2).all(|w| w[0].timestamp >= w[1].timestamp));
        assert_eq!(inbox[0].subject, "Angebot Videoüberwachung Lagerhalle");
        assert_eq!(inbox[0].sender, "Anna Schmidt");
        assert_eq!(inbox[0].initials, "AS");
        assert!(inbox[0].categories.iter().any(|c| c.name == "Kunde"));

        let found = e
            .messages("all-inboxes".into(), Some("rechnung".into()))
            .unwrap();
        assert_eq!(found.len(), 2);

        let home = e.home(false).unwrap();
        // Markus hat geantwortet, Kai hat ihm vorher geschrieben → braucht Kais Antwort.
        assert_eq!(home.widgets[0].title, "Wichtig");
        assert!(home.widgets[0]
            .cards
            .iter()
            .any(|c| c.sender == "Markus Becker"));
        // Auf Kais zweite gesendete Mail hat noch niemand geantwortet → Kai wartet.
        let counter = |key: &str| {
            home.widgets
                .iter()
                .find(|c| c.mailbox_key == key)
                .unwrap()
                .count
        };
        assert_eq!(counter("smart:waiting"), 1);
        // Der Posteingang zählt nur die ungelesenen Mails, nicht alle.
        assert_eq!(
            counter("all-inboxes") as usize,
            inbox.iter().filter(|m| m.unread).count()
        );
        let inbox_tile = home.widgets.iter().find(|w| w.kind == "inbox").unwrap();
        assert_eq!(inbox_tile.caption, "ungelesen");
        assert_eq!(
            counter("flagged") as usize,
            e.messages("flagged".into(), None).unwrap().len()
        );
        for key in [
            "smart:important",
            "smart:reply",
            "smart:waiting",
            "smart:invites",
            "smart:invoices",
            "smart:newsletters",
        ] {
            assert!(!e.messages(key.into(), None).unwrap().is_empty(), "{key}");
        }

        let newsletter = inbox
            .iter()
            .find(|m| m.subject.starts_with("Neue Norm"))
            .unwrap();
        let detail = e.message(newsletter.id, true).unwrap();
        assert!(detail.remote_content_blocked);
        assert!(detail.html_document.contains("invert"));
        assert!(detail.warnings.is_empty(), "{:?}", detail.warnings);
        // Einmal laden ändert nichts Dauerhaftes, Vertrauen gilt für alle Mails des Absenders.
        let once = e.message_with_images(newsletter.id, true).unwrap();
        assert!(once.remote_content_loaded && !once.remote_content_blocked && !once.sender_trusted);
        assert!(
            e.message(newsletter.id, true)
                .unwrap()
                .remote_content_blocked
        );
        e.trust_images(once.sender_email.clone(), true).unwrap();
        let trusted = e.message(newsletter.id, true).unwrap();
        assert!(trusted.sender_trusted && trusted.remote_content_loaded);
        e.trust_images(once.sender_email.clone(), false).unwrap();
        assert!(
            e.message(newsletter.id, true)
                .unwrap()
                .remote_content_blocked
        );

        let invoice = inbox
            .iter()
            .find(|m| m.subject == "Rechnung 2026-11873")
            .unwrap();
        let detail = e.message(invoice.id, false).unwrap();
        assert_eq!(detail.attachments.len(), 1);
        assert_eq!(detail.attachments[0].name, "Rechnung_2026-11873.pdf");
        assert_eq!(detail.sender, "Elektro Großhandel Süd");
        let file = e.attachment(invoice.id, 0).unwrap();
        assert_eq!(file.name, "Rechnung_2026-11873.pdf");
        assert!(file.data.starts_with(b"%PDF"));

        e.set_read(invoice.id, true).unwrap();
        e.set_flagged(invoice.id, true).unwrap();
        let again = e.messages("flagged".into(), None).unwrap();
        assert!(again.iter().any(|m| m.id == invoice.id && !m.unread));
    }

    #[test]
    fn same_reply_never_gives_two_drafts() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let first = e.messages("all-inboxes".into(), None).unwrap()[0].clone();
        let count = |e: &MailEngine| e.messages("all-drafts".into(), None).map(|l| l.len()).unwrap_or(0);
        let before = count(&e);
        let mut a = e.reply_draft(first.id, false).unwrap();
        a.body = "Erster Stand\n".into();
        let saved = e.save_draft(a).unwrap();
        // Unverändert noch einmal schließen: nichts Neues.
        let again = e.save_draft(e.edit_draft(saved.draft_id).unwrap()).unwrap();
        assert_eq!(again.draft_id, saved.draft_id);
        // Dieselbe Mail noch einmal beantworten: ersetzt den Entwurf statt einen zweiten anzulegen.
        let mut b = e.reply_draft(first.id, false).unwrap();
        b.body = "Zweiter Stand\n".into();
        e.save_draft(b).unwrap();
        assert_eq!(count(&e), before + 1);
    }

    #[test]
    fn drafts_are_saved_reopened_and_sent() {
        let (e, _d) = engine();
        let id = e.add_demo_account().unwrap();
        let first = e.messages("all-inboxes".into(), None).unwrap()[0].clone();

        // Antwort ohne Empfänger-Prüfung als Entwurf speichern.
        let mut draft = e.reply_draft(first.id, false).unwrap();
        draft.body = "Kommt morgen.\n".into();
        let saved = e.save_draft(draft).unwrap();
        assert!(saved.draft_id != 0);
        assert!(e.is_draft(saved.draft_id));
        assert!(!e.is_draft(first.id));

        // Wieder öffnen: alles wie vorher, inklusive Bezug zur Ursprungsmail.
        let again = e.edit_draft(saved.draft_id).unwrap();
        assert_eq!(again.kind, DraftKind::Reply);
        assert_eq!(again.original_id, first.id);
        assert_eq!(again.body, "Kommt morgen.\n");
        assert_eq!(again.draft_id, saved.draft_id);

        // Erneut speichern ersetzt die alte Fassung.
        let mut changed = again;
        changed.body = "Kommt übermorgen.\n".into();
        let second = e.save_draft(changed).unwrap();
        assert!(!e.is_draft(saved.draft_id));
        assert_eq!(
            e.edit_draft(second.draft_id).unwrap().body,
            "Kommt übermorgen.\n"
        );

        // Neuer Entwurf ganz ohne Empfänger.
        let mut blank = e.new_draft(id).unwrap();
        blank.subject = "Notiz".into();
        let note = e.save_draft(blank).unwrap();
        assert_eq!(e.edit_draft(note.draft_id).unwrap().subject, "Notiz");

        // Senden räumt den Entwurf weg.
        let to_send = e.edit_draft(second.draft_id).unwrap();
        e.send(to_send).unwrap();
        assert!(!e.is_draft(second.draft_id));
    }

    #[test]
    fn print_document_has_a_header() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let first = e.messages("all-inboxes".into(), None).unwrap()[0].clone();
        let doc = e.print_document(first.id).unwrap();
        assert!(doc.contains("<div class=\"m42-wrap\"><div style="));
        assert!(doc.contains(">Von</td>"));
        assert!(doc.contains(">Datum</td>"));
        assert!(doc.contains(&first.subject));
        assert!(doc.contains("default-src 'none'"));
    }

    #[test]
    fn outbox_undo_later_and_send() {
        let (e, _dir) = engine();
        let id = e.add_demo_account().unwrap();
        let mut draft = e.new_draft(id).unwrap();
        draft.to = "Anna Schmidt <anna@bau-schmidt.example>".into();
        draft.subject = "Angebot".into();
        assert_eq!(e.undo_send_seconds(), 10);

        // Senden mit Bedenkzeit, dann zurückholen.
        let entry = e.send_with_undo(draft.clone()).unwrap();
        assert!(entry.undo);
        assert_eq!(e.outbox().len(), 1);
        assert!(
            e.send_due().sent.is_empty(),
            "vor Ablauf der Bedenkzeit geht nichts raus"
        );
        let back = e.cancel_outbox(entry.id).unwrap();
        assert_eq!(back, draft);
        assert!(e.outbox().is_empty());
        assert!(e.cancel_outbox(entry.id).is_err());

        // Später senden, dann vorziehen.
        let option = e.send_later_options().remove(0);
        let later = e.send_later(draft.clone(), option.at).unwrap();
        assert!(!later.undo);
        assert!(e.send_later(draft.clone(), 5).is_err());
        assert_eq!(e.send_due().waiting, 1);
        e.send_outbox_now(later.id).unwrap();
        let report = e.send_due();
        assert_eq!(report.sent.len(), 1, "{:?}", report.failed);
        assert_eq!(report.waiting, 0);

        // Ohne Empfänger kommt nichts in den Postausgang.
        draft.to = String::new();
        assert!(e.send_with_undo(draft).is_err());
        e.set_undo_send_seconds(0).unwrap();
        assert_eq!(e.undo_send_seconds(), 0);
    }

    #[test]
    fn snippets_save_change_delete() {
        let (e, _dir) = engine();
        assert_eq!(e.snippets().len(), 3);
        let new = e
            .save_snippet(TextSnippet {
                id: String::new(),
                title: " Rückruf ".into(),
                text: "Hallo {vorname},\nich rufe Sie zurück.\n".into(),
            })
            .unwrap();
        assert_eq!(new.title, "Rückruf");
        assert_eq!(e.snippets().len(), 4);
        let text = e
            .snippet_text(new.id.clone(), "Arthur Dent <a@erde.example>".into())
            .unwrap();
        assert_eq!(text, "Hallo Arthur,\nich rufe Sie zurück.");
        e.save_snippet(TextSnippet {
            title: "Rückruf heute".into(),
            ..new.clone()
        })
        .unwrap();
        assert_eq!(e.snippets().len(), 4);
        assert_eq!(e.snippets()[3].title, "Rückruf heute");
        e.delete_snippet(new.id.clone()).unwrap();
        assert_eq!(e.snippets().len(), 3);
        assert!(e
            .save_snippet(TextSnippet {
                id: String::new(),
                title: " ".into(),
                text: "x".into()
            })
            .is_err());
        for s in e.snippets() {
            e.delete_snippet(s.id).unwrap();
        }
        assert!(e.snippets().is_empty());
    }

    #[test]
    fn signature_per_account_from_answers() {
        let (e, _d) = engine();
        let id = e.add_demo_account().unwrap();
        let mut sig = e.account_signature(id).unwrap();
        assert!(!sig.own);
        assert_eq!(sig.answers.greeting, "Mit freundlichen Grüßen");
        sig.answers.name = "Kai Muster".into();
        sig.answers.role = "Technik".into();
        let text = e.build_signature(sig.answers.clone());
        assert!(text.contains("Kai Muster\nTechnik"));
        e.save_account_signature(id, sig.answers.clone(), text.clone())
            .unwrap();
        let again = e.account_signature(id).unwrap();
        assert!(again.own);
        assert_eq!(again.answers, sig.answers);
        assert_eq!(again.text, text);
        assert!(e
            .new_draft(id)
            .unwrap()
            .body
            .contains("Kai Muster\nTechnik"));
    }

    #[test]
    fn home_widgets_can_be_rearranged() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let item = |kind: &str, size| HomeLayoutItem {
            kind: kind.into(),
            size,
        };
        e.set_home_layout(vec![
            item("invoices", HomeSize::Medium),
            item("gibt-es-nicht", HomeSize::Small),
            item("reply", HomeSize::Small),
            item("invoices", HomeSize::Large),
        ])
        .unwrap();
        let home = e.home(false).unwrap();
        let kinds: Vec<&str> = home.widgets.iter().map(|w| w.kind.as_str()).collect();
        assert_eq!(kinds, ["invoices", "reply"]);
        assert_eq!(home.widgets[0].size, HomeSize::Medium);
        assert!(home.widgets[0].cards.len() <= 3);
        assert!(home.widgets[1].cards.is_empty());
        assert_eq!(home.available.len(), 10);

        // Auch eine leere Seite bleibt leer, bis man zurücksetzt.
        e.set_home_layout(vec![]).unwrap();
        assert!(e.home(false).unwrap().widgets.is_empty());
        e.reset_home_layout().unwrap();
        assert_eq!(e.home(false).unwrap().widgets.len(), 10);
    }

    #[test]
    fn settings_roundtrip_and_theme() {
        let (e, _d) = engine();
        let mut s = e.settings();
        assert_eq!(s, AppSettings::default());
        s.theme_mode = crate::ThemeMode::Dark;
        s.font_family = "Inter".into();
        s.font_scale = crate::FontScale::Large;
        s.density = crate::Density::Compact;
        s.ai_enabled = true;
        e.save_settings(s.clone()).unwrap();
        assert_eq!(e.settings(), s);
        let t = e.theme(true);
        assert!(t.dark);
        assert_eq!(t.typography.font_family, "Inter");
        assert!(t.typography.body > 14.0);
        assert_eq!(t.metrics.avatar_size, 0.0);
    }

    #[test]
    fn suggestions() {
        let s = suggest("kai@firma.de");
        assert_eq!(s.imap_host, "imap.firma.de");
        assert_eq!(s.username, "kai@firma.de");
        assert_eq!(suggest("x@gmx.de").imap_host, "imap.gmx.net");
    }
    #[test]
    fn focus_inbox_puts_important_first_and_newsletters_apart() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        unflag_demo(&e); // markierte Mails stünden sonst als angeheftet oben
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        let bulk: Vec<_> = rows.iter().filter(|r| r.bulk).collect();
        assert!(!bulk.is_empty(), "das Demo-Postfach hat einen Newsletter");
        assert!(bulk.iter().all(|r| r.section == "Newsletter und Werbung"));
        // Wichtiges zuerst, Newsletter zuletzt, dazwischen nach Datum.
        let first_other = rows.iter().position(|r| r.section != "Wichtig").unwrap();
        assert!(rows[first_other..].iter().all(|r| r.section != "Wichtig"));
        let first_bulk = rows.iter().position(|r| r.bulk).unwrap();
        assert!(rows[first_bulk..].iter().all(|r| r.bulk));
        assert!(rows[..first_bulk]
            .iter()
            .all(|r| !r.important || r.section == "Wichtig"));
        // In anderen Listen und mit Suche bleibt alles wie gewohnt.
        assert!(e
            .messages("flagged".into(), None)
            .unwrap()
            .iter()
            .all(|r| !r.bulk));
        assert!(e
            .messages("all-inboxes".into(), Some("Norm".into()))
            .unwrap()
            .iter()
            .all(|r| !r.bulk));
        // Abgeschaltet: wieder rein nach Datum.
        e.set_ui_state("focus".into(), "0".into()).unwrap();
        let plain = e.messages("all-inboxes".into(), None).unwrap();
        assert_eq!(plain.len(), rows.len());
        assert!(plain.iter().all(|r| !r.bulk && r.section != "Wichtig"));
        assert!(plain.windows(2).all(|w| w[0].timestamp >= w[1].timestamp));
    }

    #[test]
    fn full_text_search_finds_words_deep_in_the_mail() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        // Vor dem Index: das Wort steht nur weit hinten im Text, nicht in Betreff oder Vorschau.
        let before = e.messages("everything".into(), Some("Personen".into())).unwrap();
        assert!(before.is_empty(), "{:?}", before.iter().map(|m| &m.subject).collect::<Vec<_>>());
        let mut state = e.search_index_step(3).unwrap();
        while !state.done {
            state = e.search_index_step(3).unwrap();
        }
        assert_eq!(state.indexed, state.total);
        let hits = e.messages("everything".into(), Some("personen".into())).unwrap();
        assert_eq!(hits.iter().map(|m| m.subject.as_str()).collect::<Vec<_>>(), vec!["Angebot Videoüberwachung Lagerhalle"]);
        // Wortanfang reicht, alle Wörter müssen vorkommen.
        assert!(!e.messages("everything".into(), Some("Zugriff Person".into())).unwrap().is_empty());
        assert!(e.messages("everything".into(), Some("Zugriff Giraffe".into())).unwrap().is_empty());
        assert!(e.search_index_state().unwrap().done);
    }

    #[test]
    fn search_filters_narrow_the_hits() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let all = e.messages("everything".into(), Some("e".into())).unwrap();
        let with = e
            .messages("everything".into(), Some("e hat:anhang".into()))
            .unwrap();
        assert!(!with.is_empty() && with.len() < all.len());
        assert!(with.iter().all(|m| m.has_attachments));
        let anna = e
            .messages("everything".into(), Some("von:anna".into()))
            .unwrap();
        assert!(!anna.is_empty());
        assert!(anna.iter().all(|m| m.sender.contains("Anna")));
        let today = e
            .messages("everything".into(), Some("seit:heute".into()))
            .unwrap();
        let ever = e
            .messages("everything".into(), Some("seit:3650".into()))
            .unwrap();
        assert!(!today.is_empty() && today.len() < ever.len());
        let account = e.accounts().unwrap()[0].id;
        let mine = e
            .messages("everything".into(), Some(format!("konto:{account}")))
            .unwrap();
        assert_eq!(mine.len(), ever.len());
        assert!(e
            .messages("everything".into(), Some("konto:999999".into()))
            .unwrap()
            .is_empty());
    }

    #[test]
    fn out_of_office_on_the_demo_account() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let account = e.accounts().unwrap()[0].id;
        let before = e.out_of_office(account).unwrap();
        assert!(before.supported && !before.active && before.text.is_empty());
        let mut wanted = OutOfOffice {
            active: true,
            subject: "Bin im Urlaub".into(),
            from_day: "2026-12-20".into(),
            until_day: "2027-01-06".into(),
            ..OutOfOffice::default()
        };
        assert!(e.set_out_of_office(account, wanted.clone()).is_err()); // ohne Text
        wanted.text = "Ich bin ab 7. Januar wieder da.".into();
        let on = e.set_out_of_office(account, wanted.clone()).unwrap();
        assert!(on.active);
        assert_eq!(on.text, wanted.text);
        assert_eq!(on.until_day, "2027-01-06");
        wanted.active = false;
        let off = e.set_out_of_office(account, wanted).unwrap();
        assert!(!off.active);
        assert_eq!(off.subject, "Bin im Urlaub");
    }

    #[test]
    fn big_thought_chat_needs_the_ai_on_and_a_question() {
        let (e, _dir) = engine();
        let ask = |text: &str| {
            vec![AiChatTurn {
                from_me: true,
                text: text.into(),
            }]
        };
        assert!(matches!(
            e.ai_chat(ask("Hallo")),
            Err(Mail42Error::InvalidInput(_))
        ));
        let mut s = e.settings();
        s.ai_enabled = true;
        s.ai_provider = crate::settings::AiProvider::Claude;
        e.save_settings(s).unwrap();
        // Ohne Frage am Ende gibt es nichts zu fragen.
        let only_answer = vec![AiChatTurn {
            from_me: false,
            text: "Hallo".into(),
        }];
        assert!(matches!(
            e.ai_chat(only_answer),
            Err(Mail42Error::InvalidInput(_))
        ));
        // Ohne Schlüssel sagt Mail42, was fehlt, statt Claude zu fragen.
        let err = e.ai_chat(ask("Was ist die Antwort?")).unwrap_err();
        assert!(err.to_string().contains("Schlüssel"), "{err}");
    }

    #[test]
    fn ai_needs_to_be_on_and_set_up_and_the_demo_account_shows_an_example() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        let anna = inbox.iter().find(|m| m.sender == "Anna Schmidt").unwrap();
        // Aus: nichts geht, mit klarem Satz.
        assert!(matches!(
            e.ai_summary(anna.id),
            Err(Mail42Error::InvalidInput(_))
        ));
        assert!(!e.ai_setup().ready);
        let mut s = e.settings();
        s.ai_enabled = true;
        s.ai_provider = crate::settings::AiProvider::Local;
        e.save_settings(s).unwrap();
        assert!(!e.ai_setup().ready, "Adresse und Modell fehlen noch");
        assert!(e
            .set_ai_setup(
                "server:11434".into(),
                "llama3.1".into(),
                "".into(),
                "".into()
            )
            .is_err());
        let setup = e
            .set_ai_setup(
                "http://127.0.0.1:11434/v1".into(),
                "llama3.1".into(),
                "".into(),
                "".into(),
            )
            .unwrap();
        assert!(setup.ready);
        assert!(!setup.has_local_key && !setup.has_claude_key);
        // Das Beispielkonto fragt keine KI, sagt das aber dazu.
        let summary = e.ai_summary(anna.id).unwrap();
        assert_eq!(summary.source, "Beispiel");
        assert!(summary.text.contains("Anna Schmidt"));
        assert!(!summary.note.is_empty());
        assert!(e.ai_reply(anna.id).unwrap().text.starts_with("Guten Tag"));
    }

    #[test]
    fn categories_and_work_state_are_set_and_warn_before_a_double_reply() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let find = |e: &MailEngine| {
            e.messages("all-inboxes".into(), None)
                .unwrap()
                .into_iter()
                .find(|m| m.sender == "Lager")
                .unwrap()
        };
        let mail = find(&e);
        assert_eq!(mail.work_state, WorkState::Open);

        // Kategorie mit Leerzeichen und Umlaut setzen und wieder wegnehmen.
        e.set_category(vec![mail.id], "Büro Süd".into(), true)
            .unwrap();
        assert!(find(&e).categories.iter().any(|c| c.name == "Büro Süd"));
        assert!(e
            .category_names()
            .unwrap()
            .contains(&"Büro Süd".to_string()));
        assert!(e
            .sidebar()
            .unwrap()
            .iter()
            .flat_map(|g| g.items.iter())
            .any(|i| i.title == "Büro Süd"));
        e.set_category(vec![mail.id], "Büro Süd".into(), false)
            .unwrap();
        assert!(!find(&e).categories.iter().any(|c| c.name == "Büro Süd"));
        assert!(e.set_category(vec![mail.id], "$Junk".into(), true).is_err());
        assert!(e.set_category(vec![mail.id], " ".into(), true).is_err());

        // In Arbeit: mit eigenem Namen, ohne dass der Stand als Kategorie auftaucht.
        e.set_team_name("Kai".into()).unwrap();
        let before = find(&e).categories.len();
        assert_eq!(
            e.set_work_state(vec![mail.id], WorkState::InProgress)
                .unwrap(),
            "Mail ist in Arbeit"
        );
        let row = find(&e);
        assert_eq!(row.work_state, WorkState::InProgress);
        assert_eq!(row.handler, "Kai");
        assert!(row.handled_by_me);
        assert_eq!(row.categories.len(), before);
        assert_eq!(e.reply_warning(mail.id).unwrap(), "");
        assert!(!e
            .category_names()
            .unwrap()
            .iter()
            .any(|n| n.starts_with("m42.")));

        // Am Rechner von Simone sieht dieselbe Mail anders aus.
        e.set_team_name("Simone Müller".into()).unwrap();
        assert!(!find(&e).handled_by_me);
        assert_eq!(
            e.reply_warning(mail.id).unwrap(),
            "Kai bearbeitet diese Mail gerade."
        );
        e.set_work_state(vec![mail.id], WorkState::Done).unwrap();
        let row = find(&e);
        assert_eq!(
            (row.work_state, row.handler.as_str()),
            (WorkState::Done, "Simone Müller")
        );
        e.set_work_state(vec![mail.id], WorkState::Open).unwrap();
        let row = find(&e);
        assert_eq!(
            (row.work_state, row.handler.as_str()),
            (WorkState::Open, "")
        );

        // Zuweisen: Die Mail trägt den Namen der Kollegin, der Name wird gemerkt.
        e.set_team_name("Kai".into()).unwrap();
        assert!(e.team_members().unwrap().is_empty());
        assert_eq!(
            e.assign_messages(vec![mail.id], " Simone Müller ".into())
                .unwrap(),
            "Mail ist Simone Müller zugewiesen"
        );
        let row = find(&e);
        assert_eq!(
            (row.work_state, row.handler.as_str(), row.handled_by_me),
            (WorkState::InProgress, "Simone Müller", false)
        );
        assert_eq!(e.team_members().unwrap(), vec!["Simone Müller"]);
        e.set_work_state(vec![mail.id], WorkState::Open).unwrap();
        assert_eq!(e.team_members().unwrap(), vec!["Simone Müller"]);
        assert!(e.assign_messages(vec![mail.id], "  ".into()).is_err());
    }

    #[test]
    fn a_mail_chain_reads_like_a_chat() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let rows = e
            .store()
            .list(&crate::store::MessageFilter::Everything, None, 100)
            .unwrap();
        let id = rows
            .iter()
            .find(|m| m.subject == "Re: Wartungstermin Alarmanlage")
            .unwrap()
            .id;
        let view = e.chat_view(id).unwrap().expect("Kette");
        let texts: Vec<(&str, bool)> = view
            .bubbles
            .iter()
            .map(|b| (b.full.as_str(), b.mine))
            .collect();
        assert_eq!(texts.len(), 3, "{texts:?}");
        assert!(texts[0].0.starts_with("wann steht") && !texts[0].1);
        assert!(texts[1].0.starts_with("wir würden") && texts[1].1);
        assert!(texts[2].0.starts_with("der kommende Dienstag") && !texts[2].1);
        assert_eq!(view.reply_to, id);
        assert_eq!(view.title, "Markus Becker");
        let d = e.chat_reply(id, "Ja, 7 Uhr passt.".into()).unwrap();
        assert!(
            d.body.starts_with("Hallo Markus,\n\nJa, 7 Uhr passt."),
            "{}",
            d.body
        );
        assert!(d.subject.to_lowercase().contains("wartungstermin"));
        // Einzelmails und Newsletter bleiben normal.
        let news = rows.iter().find(|m| m.is_newsletter).unwrap().id;
        assert!(e.chat_view(news).unwrap().is_none());
    }

    #[test]
    fn own_addresses_include_confirmed_and_gmail_twins() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        assert!(e.add_own_address("kein text".into()).is_err());
        e.add_own_address("Jemand@GMail.com".into()).unwrap();
        e.add_own_address("jemand@gmail.com".into()).unwrap();
        let own = e.store().own_addresses().unwrap();
        assert!(own.contains("jemand@gmail.com") && own.contains("jemand@googlemail.com"));
        assert_eq!(e.store().setting("own_extra").unwrap(), "jemand@gmail.com");
    }

    #[test]
    fn attachments_are_found_in_plain_words() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let hit = e
            .find_attachments("Zeig mir die letzte Rechnung von Elektro".into())
            .unwrap();
        assert_eq!(hit[0].name, "Rechnung_2026-11873.pdf");
        assert!(!e
            .find_attachments("Rechnungen pdf".into())
            .unwrap()
            .is_empty());
        assert!(e
            .find_attachments("Fotos Rechnung".into())
            .unwrap()
            .is_empty());
        // Beispielkonto: Antwort-Bausteine und Diktat ohne echte KI.
        let opts = e.ai_reply_options(hit[0].message_id);
        if let Ok(opts) = opts {
            assert_eq!(opts.len(), 3);
            let d = e
                .reply_draft_with(hit[0].message_id, opts[0].text.clone())
                .unwrap();
            assert!(d.body.starts_with("Hallo,"));
        }
        let said = e.ai_dictation(0, "ja das passt am montag".into()).unwrap();
        assert!(said.text.contains("Ja das passt am montag."));
    }

    /// Nimmt allen Demo-Mails die Fahne, damit Tests die reine Reihenfolge prüfen können.
    fn unflag_demo(e: &MailEngine) {
        let ids: Vec<i64> = e
            .messages("all-inboxes".into(), None)
            .unwrap()
            .iter()
            .filter(|r| r.flagged)
            .map(|r| r.id)
            .collect();
        e.set_flagged_many(ids, false).unwrap();
    }

    #[test]
    fn flagged_mails_from_other_programs_count_as_pinned() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        unflag_demo(&e);
        let last = e.messages("all-inboxes".into(), None).unwrap().last().unwrap().id;
        e.set_flagged(last, true).unwrap();
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        assert_eq!(rows[0].id, last);
        assert!(rows[0].pinned);
        assert_eq!(rows[0].section, "Angeheftet");
        // Lösen nimmt die Fahne mit weg.
        e.set_pinned(vec![last], false).unwrap();
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        assert!(rows.iter().all(|r| !r.pinned && !r.flagged));
    }

    #[test]
    fn pinned_mails_stay_on_top() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        unflag_demo(&e); // markierte Mails stünden sonst als angeheftet oben
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        let last = inbox.last().unwrap().id;
        e.set_pinned(vec![last], true).unwrap();
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        assert_eq!(rows[0].id, last);
        assert!(rows[0].pinned);
        assert_eq!(rows[0].section, "Angeheftet");
        assert!(rows[0]
            .categories
            .iter()
            .all(|c| !c.name.starts_with("m42.")));
        // Bearbeitungsstand ändern löst das Anheften nicht.
        e.set_work_state(vec![last], WorkState::InProgress).unwrap();
        e.set_work_state(vec![last], WorkState::Open).unwrap();
        assert!(e.messages("all-inboxes".into(), None).unwrap()[0].pinned);
        e.set_pinned(vec![last], false).unwrap();
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        assert!(rows.iter().all(|r| !r.pinned));
        assert_ne!(rows[0].id, last);
    }

    #[test]
    fn order_is_read_from_a_customer_mail() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        let anna = inbox.iter().find(|m| m.sender == "Anna Schmidt").unwrap();
        let order = e.order_from_message(anna.id).unwrap();
        assert_eq!(order.customer, "Anna Schmidt");
        assert_eq!(order.email, anna.sender_email);
        assert_eq!(order.subject, anna.subject);
        assert!(order.text.contains("Videoüberwachung"));
        assert!(
            !order.company.is_empty(),
            "Firma aus Adressbuch oder Signatur"
        );
        assert!(order.received_iso.starts_with("20"));
        let text = e.order_text(order.clone());
        assert!(text.starts_with("Kunde: Anna Schmidt\n"));
        // Ohne eingerichtete Adresse gibt es eine klare Meldung statt eines stillen Fehlers.
        assert!(!e.order_setup().has_token && e.order_setup().url.is_empty());
        assert!(matches!(
            e.send_order(order),
            Err(Mail42Error::InvalidInput(_))
        ));
        assert!(e
            .set_order_setup("http://leitstand.example/x".into(), String::new())
            .is_err());
        let setup = e
            .set_order_setup(
                "https://leitstand.example/api/auftraege".into(),
                String::new(),
            )
            .unwrap();
        assert_eq!(setup.url, "https://leitstand.example/api/auftraege");
    }

    #[test]
    fn snoozed_mail_hides_and_comes_back_unread() {
        let (e, _dir) = engine();
        e.add_demo_account().unwrap();
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        let first = inbox[0].id;
        e.set_read(first, true).unwrap();
        let until = Local::now().timestamp() + 3600;
        let said = e.snooze_messages(vec![first], until).unwrap();
        assert!(said.starts_with("Zurückgestellt bis "), "{said}");
        assert!(e
            .messages("all-inboxes".into(), None)
            .unwrap()
            .iter()
            .all(|m| m.id != first));
        let snoozed = e.messages("smart:snoozed".into(), None).unwrap();
        assert_eq!(snoozed.len(), 1);
        assert_eq!(snoozed[0].id, first);
        let side = e.sidebar().unwrap();
        assert!(side[0]
            .items
            .iter()
            .any(|i| i.key == "smart:snoozed" && i.unread == 1));
        assert!(e.snooze_messages(vec![first], 5).is_err());

        // Der Zeitpunkt ist da: wieder im Eingang, ungelesen, und der Eintrag links ist weg.
        e.store()
            .snooze(first, Local::now().timestamp() - 1)
            .unwrap();
        let back = e.messages("all-inboxes".into(), None).unwrap();
        let row = back
            .iter()
            .find(|m| m.id == first)
            .expect("wieder im Eingang");
        assert!(row.unread);
        assert!(e.sidebar().unwrap()[0]
            .items
            .iter()
            .all(|i| i.key != "smart:snoozed"));

        // Von Hand zurückholen.
        e.snooze_messages(vec![first], until).unwrap();
        e.unsnooze_messages(vec![first]).unwrap();
        assert!(e
            .messages("all-inboxes".into(), None)
            .unwrap()
            .iter()
            .any(|m| m.id == first));
    }

    #[test]
    fn invitation_is_shown_answered_and_lands_in_the_calendar() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        let invite = inbox
            .iter()
            .find(|m| m.subject.starts_with("Einladung"))
            .unwrap();
        let card = e.message(invite.id, false).unwrap().invitation.unwrap();
        assert_eq!(card.kind, InviteKind::Request);
        assert_eq!(card.title, "Baubesprechung Neubau Kita");
        assert_eq!(card.organizer, "Thomas Weber");
        assert_eq!(card.location, "Baubüro Kita Nord, Parkweg 2");
        assert!(card.can_answer && card.event_id == 0 && card.my_status.is_empty());
        // Eine normale Mail hat keine Einladung.
        let other = inbox.iter().find(|m| m.id != invite.id).unwrap();
        assert!(e.message(other.id, false).unwrap().invitation.is_none());

        let agenda_before: usize = e
            .calendar_agenda(14)
            .unwrap()
            .iter()
            .map(|d| d.events.len())
            .sum();
        let out = e
            .answer_invitation(invite.id, InviteAnswer::Accept)
            .unwrap();
        assert_eq!(out.message, "Im Kalender eingetragen");
        let card = e.message(invite.id, false).unwrap().invitation.unwrap();
        assert_eq!(card.my_status, "accepted");
        assert_eq!(card.status_text, "Du hast zugesagt.");
        assert!(card.event_id != 0);
        let agenda: Vec<CalendarEvent> = e
            .calendar_agenda(14)
            .unwrap()
            .into_iter()
            .flat_map(|d| d.events)
            .collect();
        assert_eq!(agenda.len(), agenda_before + 1);
        let event = agenda.iter().find(|x| x.id == card.event_id).unwrap();
        assert_eq!(event.my_status, "accepted");
        assert_eq!(event.organizer, "Thomas Weber");
        // Die Antwort liegt in „Gesendet“ und trägt den Kalenderteil für das Programm des Einladenden.
        let items = e.sidebar().unwrap()[1].items.clone();
        let sent_key = items
            .iter()
            .find(|i| i.title == "Gesendet")
            .unwrap()
            .key
            .clone();
        let sent = e.messages(sent_key, None).unwrap();
        let reply = sent
            .iter()
            .find(|m| m.subject == "Zugesagt: Baubesprechung Neubau Kita")
            .unwrap();
        let raw = e.store().raw(reply.id).unwrap().unwrap();
        assert!(String::from_utf8_lossy(&raw).contains("method=REPLY"));
        let back = crate::calendar::parse_ics(&crate::calendar::invite_text(&raw).unwrap());
        assert_eq!(back.method, "REPLY");
        assert_eq!(back.events[0].attendees.len(), 1);
        assert_eq!(back.events[0].attendees[0].status, "ACCEPTED");
        assert_eq!(
            back.events[0].organizer.email,
            "t.weber@stadtwerke-nord.example"
        );

        // Absagen nimmt den Termin wieder heraus, die Antwort bleibt an der Mail stehen.
        e.answer_invitation(invite.id, InviteAnswer::Decline)
            .unwrap();
        let card = e.message(invite.id, false).unwrap().invitation.unwrap();
        assert_eq!((card.event_id, card.my_status.as_str()), (0, "declined"));

        // Aus einer normalen Mail wird ein Terminvorschlag.
        let draft = e.event_from_message(other.id).unwrap();
        assert!(!draft.title.is_empty());
        let id = e.save_event(draft).unwrap();
        assert!(e.edit_event(id).is_ok());
        e.delete_event(id).unwrap();

        // Das Adressbuch geht bei den Vorschlägen vor.
        assert_eq!(
            e.suggest_contacts("Julia B".into())[0],
            "Julia Becker <leitung@kita-nord.example>"
        );
        let from_mail = e.contact_from_message(invite.id).unwrap();
        assert!(from_mail.id != 0, "Thomas Weber steht schon im Adressbuch");
        assert_eq!(e.contacts(Some("weber".into())).unwrap().len(), 1);
    }
}

#[cfg(test)]
mod speed_probe {
    use super::*;
    /// Ein Ordner mit vielen Mails muss sofort aufgehen (Kai: Durchklicken war zäh).
    #[test]
    fn folder_with_many_mails_opens_fast() {
        let dir = tempfile::tempdir().unwrap();
        let e = MailEngine::open(dir.path().to_string_lossy().into()).unwrap();
        e.add_demo_account().unwrap();
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        let (acc, folder) = {
            let s = e.store();
            let m = s.message(inbox[0].id).unwrap();
            (m.account_id, m.folder_id)
        };
        {
            let s = e.store();
            s.conn.execute_batch("BEGIN").unwrap();
            for i in 0..6000u32 {
                let p = crate::mime::Parsed {
                    message_id: format!("m{i}@x"),
                    refs: if i % 3 == 0 {
                        vec![]
                    } else {
                        vec![format!("m{}@x", i - 1)]
                    },
                    subject: format!(
                        "{}Betreff {}",
                        if i % 4 == 0 { "Re: " } else { "" },
                        i % 300
                    ),
                    from_name: format!("Name {}", i % 50),
                    from_email: format!("a{}@b.de", i % 50),
                    to_emails: vec![],
                    date: 1_700_000_000 + i as i64 * 600,
                    preview: "Vorschau ".repeat(10),
                    has_attachments: false,
                    is_newsletter: i % 7 == 0,
                    has_invite: false,
                    is_invoice: false,
                };
                s.insert_message(
                    acc,
                    folder,
                    &crate::store::NewMessage {
                        uid: 100000 + i,
                        parsed: &p,
                        seen: i % 5 != 0,
                        flagged: false,
                        answered: false,
                        keywords: &[],
                        raw: None,
                    },
                )
                .unwrap();
            }
            s.conn.execute_batch("COMMIT").unwrap();
        }
        for key in [format!("folder:{folder}"), "all-inboxes".into()] {
            let t = std::time::Instant::now();
            let n = e.messages(key.clone(), None).unwrap().len();
            assert_eq!(n, 5000, "{key}");
            assert!(
                t.elapsed() < std::time::Duration::from_secs(2),
                "{key}: {:?}",
                t.elapsed()
            );
        }
    }

    /// Ein nachgebauter Firmen-Postfach-Server mit Anmeldung nach MCP-Spezifikation: 401 mit
    /// `WWW-Authenticate`, Beschreibungen unter `.well-known`, Registrierung, Schlüssel mit PKCE und
    /// `resource`, Erneuerung mit neuem dauerhaftem Schlüssel.
    #[test]
    fn big_thought_signs_in_to_a_protected_mcp_server() {
        use std::io::{Read, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let origin = format!("http://127.0.0.1:{}", listener.local_addr().unwrap().port());
        let url = format!("{origin}/mcp");
        let seen = Arc::new(Mutex::new(Vec::<String>::new()));
        {
            let origin = origin.clone();
            let seen = seen.clone();
            std::thread::spawn(move || loop {
                let Ok((mut stream, _)) = listener.accept() else {
                    return;
                };
                let mut buf = Vec::new();
                let mut chunk = [0u8; 8192];
                loop {
                    let n = stream.read(&mut chunk).unwrap_or(0);
                    buf.extend_from_slice(&chunk[..n]);
                    let text = String::from_utf8_lossy(&buf).to_string();
                    if let Some(end) = text.find("\r\n\r\n") {
                        let len = text
                            .lines()
                            .find_map(|l| {
                                l.to_lowercase()
                                    .strip_prefix("content-length:")
                                    .map(|v| v.trim().parse::<usize>().unwrap())
                            })
                            .unwrap_or(0);
                        if buf.len() >= end + 4 + len {
                            break;
                        }
                    }
                    if n == 0 {
                        break;
                    }
                }
                let request = String::from_utf8_lossy(&buf).to_string();
                seen.lock().unwrap().push(request.clone());
                let first = request.lines().next().unwrap_or("").to_string();
                let lower = request.to_lowercase();
                let body = request.split("\r\n\r\n").nth(1).unwrap_or("").to_string();
                let json = |v: serde_json::Value| {
                    ("200 OK", "application/json", v.to_string(), String::new())
                };
                let (status, ctype, answer, extra) = if first.starts_with("POST /mcp") {
                    if lower.contains("authorization: bearer a1")
                        || lower.contains("authorization: bearer a2")
                    {
                        let call: serde_json::Value = serde_json::from_str(&body).unwrap();
                        match call["method"].as_str().unwrap() {
                            "initialize" => json(
                                serde_json::json!({"jsonrpc":"2.0","id":call["id"],"result":{"protocolVersion":"2025-06-18"}}),
                            ),
                            "notifications/initialized" => (
                                "202 Accepted",
                                "application/json",
                                String::new(),
                                String::new(),
                            ),
                            _ => json(
                                serde_json::json!({"jsonrpc":"2.0","id":call["id"],"result":{"tools":[{"name":"search_emails","inputSchema":{"type":"object"}},{"name":"read_email","inputSchema":{"type":"object"}}]}}),
                            ),
                        }
                    } else {
                        ("401 Unauthorized", "application/json", "{}".into(), format!("WWW-Authenticate: Bearer resource_metadata=\"{origin}/.well-known/oauth-protected-resource/mcp\", scope=\"mail\"\r\n"))
                    }
                } else if first.starts_with("GET /.well-known/oauth-protected-resource/mcp") {
                    json(
                        serde_json::json!({"resource": format!("{origin}/mcp"), "authorization_servers": [origin.clone()]}),
                    )
                } else if first.starts_with("GET /.well-known/oauth-authorization-server ") {
                    json(serde_json::json!({
                        "issuer": origin.clone(),
                        "authorization_endpoint": format!("{origin}/authorize"),
                        "token_endpoint": format!("{origin}/token"),
                        "registration_endpoint": format!("{origin}/register"),
                        "code_challenge_methods_supported": ["S256"],
                    }))
                } else if first.starts_with("POST /register") {
                    assert!(body.contains("http://127.0.0.1:"), "{body}");
                    (
                        "201 Created",
                        "application/json",
                        serde_json::json!({"client_id":"mail42-client"}).to_string(),
                        String::new(),
                    )
                } else if first.starts_with("POST /token") {
                    if body.contains("grant_type=authorization_code") {
                        assert!(
                            body.contains("code=der-code")
                                && body.contains("code_verifier=")
                                && body.contains("resource="),
                            "{body}"
                        );
                        json(
                            serde_json::json!({"access_token":"A1","refresh_token":"R1","expires_in":3600}),
                        )
                    } else {
                        assert!(
                            body.contains("refresh_token=R1") && body.contains("resource="),
                            "{body}"
                        );
                        json(
                            serde_json::json!({"access_token":"A2","refresh_token":"R2","expires_in":3600}),
                        )
                    }
                } else {
                    ("404 Not Found", "text/plain", String::new(), String::new())
                };
                let reply = format!(
                    "HTTP/1.1 {status}\r\nContent-Type: {ctype}\r\n{extra}Content-Length: {}\r\nConnection: close\r\n\r\n{answer}",
                    answer.len()
                );
                let _ = stream.write_all(reply.as_bytes());
            });
        }

        let (e, _dir) = crate::engine::tests::engine();
        // Ohne Anmeldung: klare Bitte, sich anzumelden.
        e.set_mcp_setup(url.clone(), String::new()).unwrap();
        let err = e.mcp_check().unwrap_err().to_string();
        assert!(err.contains("Anmelden"), "{err}");

        let browser = e.mcp_sign_in_begin(url.clone()).unwrap();
        assert!(browser.starts_with(&format!("{origin}/authorize?")));
        assert!(browser.contains("code_challenge_method=S256"));
        assert!(browser.contains("client_id=mail42-client"));
        assert!(browser.contains(&format!("resource={}", crate::oauth::url_encode(&url))));
        assert!(browser.contains("scope=mail"));
        let param = |name: &str| {
            browser
                .split(['?', '&'])
                .find_map(|kv| kv.strip_prefix(&format!("{name}=")))
                .unwrap()
                .to_string()
        };
        let redirect = param("redirect_uri")
            .replace("%3A", ":")
            .replace("%2F", "/");
        let state = param("state");
        // Der „Browser“ liefert den Code ab.
        let deliver = std::thread::spawn(move || {
            std::thread::sleep(std::time::Duration::from_millis(200));
            let address = redirect
                .trim_start_matches("http://")
                .split('/')
                .next()
                .unwrap()
                .to_string();
            let mut stream = std::net::TcpStream::connect(address).unwrap();
            write!(
                stream,
                "GET /callback?code=der-code&state={state} HTTP/1.1\r\nHost: x\r\n\r\n"
            )
            .unwrap();
            let mut page = String::new();
            let _ = stream.read_to_string(&mut page);
            page
        });
        let setup = e.mcp_sign_in_finish().unwrap();
        assert!(setup.signed_in && !setup.has_token);
        assert!(deliver.join().unwrap().contains("Anmeldung abgeschlossen"));
        assert_eq!(
            e.mcp_check().unwrap(),
            "Verbunden. Deep Thought kann 2 Werkzeuge benutzen."
        );

        // Kurzlebiger Schlüssel abgelaufen: Mail42 erneuert ihn und merkt sich den neuen dauerhaften.
        crate::mcp_auth::forget();
        assert!(e.mcp_check().is_ok());
        let saved = crate::mcp_auth::load(&e.store()).unwrap();
        assert_eq!(saved.refresh, "R2");
        assert!(seen
            .lock()
            .unwrap()
            .iter()
            .any(|r| r.to_lowercase().contains("authorization: bearer a2")));

        // Abmelden löscht die Anmeldung vom Gerät.
        assert!(!e.mcp_sign_out().signed_in);
    }
}

/// Kai 28.12.2026: Eine Person, die im Text steht (weitergeleitete Anfrage, Kontaktformular), als Kontakt:
/// Adresse, der Name davor („Heidrun Muster (Tel. …, a@b.de)“ oder „Von: Heidrun Muster“) und die Nummer.
pub(crate) fn third_party_contact(text: &str, known: &dyn Fn(&str) -> bool) -> Option<Contact> {
    let paragraphs: Vec<String> = text
        .split("\n\n")
        .map(|p| p.lines().map(|l| l.trim_start_matches('>').trim()).collect::<Vec<_>>().join(" "))
        .collect();
    for para in &paragraphs {
        let mail: Option<String> = para
            .split(|c: char| c.is_whitespace() || ",;()<>[]\"'".contains(c))
            .map(|w| w.trim_matches(|c: char| c == '.' || c == ':').to_lowercase())
            .find(|w| {
                let Some((user, host)) = w.split_once('@') else { return false };
                !user.is_empty() && host.contains('.') && !host.starts_with('.') && !known(w)
            });
        let Some(mail) = mail else { continue };
        // Name: der Anfang des Absatzes vor „(“ oder vor der Adresse, wenn das wie ein Name aussieht.
        let looks_like_name = |t: &str| {
            let words: Vec<&str> = t.split_whitespace().collect();
            (2..=4).contains(&words.len())
                && words.iter().all(|w| w.chars().next().is_some_and(char::is_uppercase) && w.chars().all(|c| c.is_alphabetic() || c == '-' || c == '.'))
        };
        let lower = para.to_lowercase();
        let at = lower.find(&mail).unwrap_or(0);
        let head = para[..para.char_indices().map(|(i, _)| i).find(|i| *i >= at).unwrap_or(0)].to_string();
        let mut name = head.split('(').next().unwrap_or("").trim().trim_end_matches([',', ':', '-']).trim().to_string();
        if !looks_like_name(&name) {
            name.clear();
        }
        if name.is_empty() {
            for p in &paragraphs {
                for part in p.split("Von:").skip(1) {
                    let cand = part.split([',', '<', '(']).next().unwrap_or("").trim();
                    if looks_like_name(cand) && !cand.contains('@') {
                        name = cand.to_string();
                        break;
                    }
                }
                if !name.is_empty() {
                    break;
                }
            }
        }
        let phone = crate::order::phone(&para.replace(", ", "\n").replace("(", "\n"));
        return Some(Contact {
            id: 0,
            book_id: 0,
            name,
            first_name: String::new(),
            last_name: String::new(),
            company: String::new(),
            emails: vec![mail],
            phones: if phone.is_empty() { vec![] } else { vec![phone] },
            address: String::new(),
            notes: String::new(),
            initials: String::new(),
            avatar_color: String::new(),
            subtitle: String::new(),
            section: String::new(),
            book_name: String::new(),
        });
    }
    None
}

#[cfg(test)]
mod third_party_tests {
    use super::third_party_contact;

    #[test]
    fn a_forwarded_request_offers_the_customer_as_contact() {
        let text = "Hallo Kai,\n\nErika Beispiel (Rechtsanwältin, Tel. 069/123456,\nerika@example.org) hat am 22.12. über das Kontaktformular angefragt.\n\n> Von: Erika Beispiel, 22.12.2026, 20:16\n> Bitte rufen Sie mich zurück\n\nAndreas Kollege";
        let c = third_party_contact(text, &|m| m == "kollege@example.com").unwrap();
        assert_eq!(c.name, "Erika Beispiel");
        assert_eq!(c.emails, vec!["erika@example.org".to_string()]);
        assert_eq!(c.phones, vec!["069/123456".to_string()]);
        assert!(third_party_contact("Hallo, bitte zurückrufen.", &|_| false).is_none());
        assert!(third_party_contact("Schreib an erika@example.org", &|m| m == "erika@example.org").is_none());
    }
}
