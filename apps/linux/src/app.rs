//! Der Zustand der App und der Wechsel zwischen den Bereichen (Start, Startseite, Mails, Kalender, Deep Thought).

use crate::util::bg;
use crate::Launch;
use adw::prelude::*;
use gtk::{gdk, gio, glib};
use mail42_core::{ListCounts, MailEngine, MessageRow, ThemeMode};
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::sync::Arc;

/// Reiter über der Liste (wie Outlook und Android: Fokus und Sonstige, dazu Filter aus dem Sortier-Menü).
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Filter {
    Focus,
    Other,
    Everything,
    Unread,
    Flagged,
    Attachments,
}

impl Filter {
    pub fn title(self) -> &'static str {
        match self {
            Filter::Focus => "Fokus",
            Filter::Other => "Sonstige",
            Filter::Everything => "Alle",
            Filter::Unread => "Ungelesen",
            Filter::Flagged => "Markiert",
            Filter::Attachments => "Mit Anhang",
        }
    }
}

/// Bedienelemente der Mail-Ansicht, die später gefüllt werden.
pub struct MailUi {
    pub sidebar_revealer: gtk::Revealer,
    pub sidebar: gtk::Box,
    pub strip_mark: gtk::Box,
    pub strip_label: gtk::Label,
    pub list: gtk::ListBox,
    pub list_scroller: gtk::ScrolledWindow,
    pub list_title: gtk::Label,
    pub tabs: gtk::Box,
    pub search_bar: gtk::Revealer,
    pub search_entry: gtk::SearchEntry,
    pub reader: gtk::Box,
    pub status: gtk::Label,
    pub filing_hint: gtk::Revealer,
    pub filing_hint_label: gtk::Label,
}

thread_local! {
    static KEEP: RefCell<Vec<Rc<App>>> = const { RefCell::new(Vec::new()) };
}

pub struct App {
    pub engine: Arc<MailEngine>,
    pub gtk_app: adw::Application,
    pub window: adw::ApplicationWindow,
    pub toasts: adw::ToastOverlay,
    pub stack: gtk::Stack,
    pub launch: Launch,
    pub dark: Cell<bool>,
    css: gtk::CssProvider,
    pub mail: RefCell<Option<MailUi>>,
    /// Gerade gezeigter Ordner („all-inboxes“, „folder:12“, „flagged“ …).
    pub mailbox: RefCell<String>,
    pub filter: Cell<Filter>,
    pub search: RefCell<String>,
    pub rows: RefCell<Vec<MessageRow>>,
    pub counts: RefCell<Option<ListCounts>>,
    pub limit: Cell<u32>,
    /// Die Mail im Lesebereich (0 = keine).
    pub open_id: Cell<i64>,
    /// Markierte Mails (Mehrfachauswahl mit Strg oder Umschalt).
    pub picked: RefCell<Vec<i64>>,
    pub syncing: Cell<bool>,
    pub fun: Cell<bool>,
    /// Abgleich im Hintergrund läuft schon (startet beim ersten Konto).
    bg_started: Cell<bool>,
    /// Gesprächsverlauf mit Deep Thought (bleibt, solange die App läuft).
    pub bt_turns: RefCell<Vec<mail42_core::AiChatTurn>>,
    /// Wann zuletzt eine Mail in der Liste gewählt wurde (Pfeiltasten gedrückt halten).
    pub last_pick: Cell<Option<std::time::Instant>>,
    pub pick_gen: Cell<u64>,
    /// Fenster „Anhänge ablegen“, solange offen.
    pub filing: RefCell<Option<Rc<crate::filing::FilingUi>>>,
    pub filing_running: Cell<bool>,
    pub drive_waiting: Cell<bool>,
}

impl App {
    pub fn start(gtk_app: &adw::Application, launch: Launch) {
        let dir = data_dir(launch.demo);
        let engine = match MailEngine::open(dir.to_string_lossy().to_string()) {
            Ok(e) => e,
            Err(e) => {
                let w = adw::ApplicationWindow::new(gtk_app);
                let page = adw::StatusPage::builder()
                    .title("Mail42 kann nicht starten")
                    .description(e.to_string())
                    .icon_name("dialog-error-symbolic")
                    .build();
                w.set_content(Some(&page));
                w.present();
                return;
            }
        };
        if launch.demo && engine.accounts().map(|a| a.is_empty()).unwrap_or(true) {
            let _ = engine.add_demo_account();
        }

        let window = adw::ApplicationWindow::builder()
            .application(gtk_app)
            .title("Mail42")
            .default_width(1360)
            .default_height(860)
            .build();
        window.set_icon_name(Some(crate::APP_ID));
        let toasts = adw::ToastOverlay::new();
        let stack = gtk::Stack::new();
        stack.set_transition_type(gtk::StackTransitionType::Crossfade);
        stack.set_transition_duration(220);
        toasts.set_child(Some(&stack));
        window.set_content(Some(&toasts));

        let css = gtk::CssProvider::new();
        gtk::style_context_add_provider_for_display(
            &gdk::Display::default().expect("Bildschirm"),
            &css,
            gtk::STYLE_PROVIDER_PRIORITY_APPLICATION,
        );

        let fun = engine.ui_state("fun_mode".into()) != "0";
        let app = Rc::new(App {
            engine,
            gtk_app: gtk_app.clone(),
            window: window.clone(),
            toasts,
            stack,
            launch: launch.clone(),
            dark: Cell::new(false),
            css,
            mail: RefCell::new(None),
            mailbox: RefCell::new("all-inboxes".into()),
            filter: Cell::new(Filter::Focus),
            search: RefCell::new(String::new()),
            rows: RefCell::new(Vec::new()),
            counts: RefCell::new(None),
            limit: Cell::new(300),
            open_id: Cell::new(0),
            picked: RefCell::new(Vec::new()),
            syncing: Cell::new(false),
            fun: Cell::new(fun),
            bg_started: Cell::new(false),
            bt_turns: RefCell::new(Vec::new()),
            last_pick: Cell::new(None),
            pick_gen: Cell::new(0),
            filing: RefCell::new(None),
            filing_running: Cell::new(false),
            drive_waiting: Cell::new(false),
        });

        app.apply_theme();
        // Hell/Dunkel des Systems folgen, wenn so eingestellt.
        let weak = Rc::downgrade(&app);
        adw::StyleManager::default().connect_dark_notify(move |_| {
            if let Some(a) = weak.upgrade() {
                a.apply_theme();
            }
        });

        app.build_mail();
        app.install_actions();
        app.install_shortcuts();

        let view = launch.view.clone();
        let accounts = app.engine.accounts().unwrap_or_default();
        if accounts.is_empty() && view.is_empty() {
            // Noch kein Konto: erst die Begrüßung, dann gleich das Konto einrichten.
            app.show_intro(true);
        } else {
            match view.as_str() {
                "" | "intro" => {
                    if app.engine.settings().show_intro || view == "intro" {
                        app.show_intro(false)
                    } else {
                        app.show_home()
                    }
                }
                "home" => app.show_home(),
                "calendar" => app.show_calendar(),
                "bigthought" => app.show_big_thought(),
                _ => app.show_mail(),
            }
        }
        window.present();

        match view.as_str() {
            "reader" => {
                let a = app.clone();
                glib::timeout_add_local_once(std::time::Duration::from_millis(600), move || {
                    let first = a.rows.borrow().iter().find(|r| r.section != "").map(|r| r.id);
                    if let Some(id) = first.or_else(|| a.rows.borrow().first().map(|r| r.id)) {
                        a.open_message(id);
                    }
                });
            }
            "compose" => app.compose_new(),
            "settings" => app.open_settings(),
            "account" => app.add_account_dialog(),
            // Bildschirmfotos: Ablage mit dem Demo-Postfach in einen Ordner unter /tmp.
            "ablage" if launch.demo => {
                let dir = std::env::temp_dir().join("Mail42-Ablage-Demo");
                let _ = app.engine.set_filing(true, false, true, dir.to_string_lossy().to_string());
                let now = glib::real_time() / 1_000_000;
                let _ = app.engine.filing_scan_start(0, now + 60);
                for _ in 0..50 {
                    if app.engine.filing_scan_step(20).map(|s| s.finished).unwrap_or(true) {
                        break;
                    }
                }
                let _ = app.engine.filing_scan_apply();
                for _ in 0..20 {
                    if !app.engine.filing_step(10).more {
                        break;
                    }
                }
                app.open_filing();
            }
            _ => {}
        }

        app.start_background_sync();

        // Die App muss leben, solange das Fenster offen ist: alle Knöpfe halten nur
        // schwache Verweise. Ohne diesen festen Halt war die App nach dem Start weg
        // und Klicks in Liste, Seitenleiste usw. taten nichts.
        KEEP.with(|k| k.borrow_mut().push(app.clone()));
        let weak = Rc::downgrade(&app);
        app.window.connect_destroy(move |_| {
            if let Some(a) = weak.upgrade() {
                KEEP.with(|k| k.borrow_mut().retain(|x| !Rc::ptr_eq(x, &a)));
            }
        });
    }

    /// Farben aus dem Kern neu setzen (Hell, Dunkel oder wie das System).
    pub fn apply_theme(&self) {
        let settings = self.engine.settings();
        let dark = match self.launch.theme.as_str() {
            "dark" => true,
            "light" => false,
            _ => match settings.theme_mode {
                ThemeMode::Dark => true,
                ThemeMode::Light => false,
                _ => adw::StyleManager::default().system_supports_color_schemes()
                    && adw::StyleManager::default().is_dark(),
            },
        };
        let sm = adw::StyleManager::default();
        sm.set_color_scheme(match (self.launch.theme.as_str(), settings.theme_mode) {
            ("dark", _) | (_, ThemeMode::Dark) => adw::ColorScheme::ForceDark,
            ("light", _) | (_, ThemeMode::Light) => adw::ColorScheme::ForceLight,
            _ => adw::ColorScheme::Default,
        });
        let dark = if matches!(settings.theme_mode, ThemeMode::Dark | ThemeMode::Light) || !self.launch.theme.is_empty() {
            dark
        } else {
            sm.is_dark()
        };
        self.dark.set(dark);
        let theme = self.engine.theme(dark);
        self.css.load_from_string(&crate::css::build(&theme));
    }

    pub fn toast(&self, text: &str) {
        let t = adw::Toast::new(text);
        t.set_timeout(4);
        self.toasts.add_toast(t);
    }

    /// Meldung mit „Rückgängig“.
    pub fn toast_undo(&self, text: &str, seconds: u32, undo: impl Fn() + 'static) {
        let t = adw::Toast::new(text);
        t.set_button_label(Some("Rückgängig"));
        t.set_timeout(seconds.clamp(3, 30));
        t.connect_button_clicked(move |_| undo());
        self.toasts.add_toast(t);
    }

    // ------------------------------------------------------------ Bereiche

    pub fn show_mail(self: &Rc<Self>) {
        self.stack.set_visible_child_name("mail");
        self.refresh_sidebar();
        self.reload_list();
    }

    pub fn show_home(self: &Rc<Self>) {
        let page = self.build_home();
        if let Some(old) = self.stack.child_by_name("home") {
            self.stack.remove(&old);
        }
        self.stack.add_named(&page, Some("home"));
        self.stack.set_visible_child_name("home");
    }

    pub fn show_calendar(self: &Rc<Self>) {
        let page = self.build_calendar();
        if let Some(old) = self.stack.child_by_name("calendar") {
            self.stack.remove(&old);
        }
        self.stack.add_named(&page, Some("calendar"));
        self.stack.set_visible_child_name("calendar");
    }

    pub fn show_big_thought(self: &Rc<Self>) {
        let page = self.build_big_thought();
        if let Some(old) = self.stack.child_by_name("bigthought") {
            self.stack.remove(&old);
        }
        self.stack.add_named(&page, Some("bigthought"));
        self.stack.set_visible_child_name("bigthought");
    }

    pub fn show_intro(self: &Rc<Self>, then_account: bool) {
        let page = self.build_intro(then_account);
        if let Some(old) = self.stack.child_by_name("intro") {
            self.stack.remove(&old);
        }
        self.stack.add_named(&page, Some("intro"));
        self.stack.set_visible_child_name("intro");
    }

    // ------------------------------------------------------------ Abgleich

    /// Alle Konten abgleichen, danach Liste und Leiste auffrischen.
    pub fn sync_now(self: &Rc<Self>) {
        if self.syncing.replace(true) {
            return;
        }
        self.set_status("Mails werden abgeholt …");
        let engine = self.engine.clone();
        let a = self.clone();
        bg(
            move || {
                let report = engine.sync_all();
                let _ = engine.send_due();
                // Suchindex nach und nach aufbauen (für die Volltextsuche).
                for _ in 0..20 {
                    match engine.search_index_step(400) {
                        Ok(s) if !s.done => continue,
                        _ => break,
                    }
                }
                report
            },
            move |report| {
                a.syncing.set(false);
                if !report.errors.is_empty() {
                    a.set_status("");
                    a.toast(&report.errors.join("\n"));
                } else if !report.offline.is_empty() {
                    a.set_status("Offline: Mails kommen, sobald das Netz wieder da ist");
                } else {
                    a.set_status("");
                }
                a.after_change();
                a.notify_new();
                a.run_filing();
            },
        );
    }

    /// Nach jeder Änderung: Liste, Leiste und (falls offen) Startseite neu.
    pub fn after_change(self: &Rc<Self>) {
        self.refresh_sidebar();
        self.reload_list();
        match self.stack.visible_child_name().as_deref() {
            Some("home") => self.show_home(),
            _ => {}
        }
    }

    pub fn start_background_sync(self: &Rc<Self>) {
        if self.engine.accounts().map(|a| a.is_empty()).unwrap_or(true) || self.bg_started.replace(true) {
            return;
        }
        self.sync_now();
        // Alle 5 Minuten zur Sicherheit, dazu sofort bei neuer Mail (IMAP IDLE).
        let weak = Rc::downgrade(self);
        glib::timeout_add_seconds_local(300, move || match weak.upgrade() {
            Some(a) => {
                a.sync_now();
                glib::ControlFlow::Continue
            }
            None => glib::ControlFlow::Break,
        });
        // Fällige geplante Mails jede halbe Minute verschicken.
        let weak = Rc::downgrade(self);
        glib::timeout_add_seconds_local(30, move || match weak.upgrade() {
            Some(a) => {
                let engine = a.engine.clone();
                bg(move || engine.send_due(), |_| {});
                glib::ControlFlow::Continue
            }
            None => glib::ControlFlow::Break,
        });
        self.start_push();
    }

    /// Neue Mails sofort: ein Hintergrund-Faden wartet mit IMAP IDLE auf den Posteingang.
    fn start_push(self: &Rc<Self>) {
        let (tx, rx) = async_channel::unbounded::<()>();
        let engine = self.engine.clone();
        std::thread::Builder::new()
            .name("mail42-push".into())
            .spawn(move || loop {
                if engine.clone().wait_for_mail_every(25 * 60, 90) {
                    if tx.send_blocking(()).is_err() {
                        return;
                    }
                } else {
                    std::thread::sleep(std::time::Duration::from_secs(20));
                }
            })
            .ok();
        let weak = Rc::downgrade(self);
        glib::spawn_future_local(async move {
            while rx.recv().await.is_ok() {
                let Some(a) = weak.upgrade() else { return };
                let engine = a.engine.clone();
                let a2 = a.clone();
                bg(move || engine.sync_inbox(), move |_| {
                    a2.after_change();
                    a2.notify_new();
                });
            }
        });
    }

    /// Hinweis des Desktops für neue Mails (Klick öffnet Mail42).
    fn notify_new(self: &Rc<Self>) {
        if !self.engine.settings().notifications {
            let _ = self.engine.mails_to_notify();
            return;
        }
        let mails = self.engine.mails_to_notify();
        if mails.is_empty() {
            return;
        }
        let n = gio::Notification::new(&if mails.len() == 1 {
            mails[0].sender.clone()
        } else {
            format!("{} neue Mails", mails.len())
        });
        let body = mails
            .iter()
            .take(4)
            .map(|m| if mails.len() == 1 { m.subject.clone() } else { format!("{}: {}", m.sender, m.subject) })
            .collect::<Vec<_>>()
            .join("\n");
        n.set_body(Some(&body));
        if mails.len() == 1 {
            n.set_default_action_and_target_value("app.open-mail", Some(&mails[0].id.to_variant()));
        } else {
            n.set_default_action("app.show-mail");
        }
        self.gtk_app.send_notification(Some("neue-mail"), &n);
    }

    pub fn set_status(&self, text: &str) {
        if let Some(ui) = self.mail.borrow().as_ref() {
            ui.status.set_label(text);
            ui.status.set_visible(!text.is_empty());
        }
    }

    fn install_actions(self: &Rc<Self>) {
        let weak = Rc::downgrade(self);
        let open = gio::SimpleAction::new("open-mail", Some(glib::VariantTy::INT64));
        open.connect_activate(move |_, v| {
            if let (Some(a), Some(id)) = (weak.upgrade(), v.and_then(|v| v.get::<i64>())) {
                a.window.present();
                a.show_mail();
                a.open_message(id);
            }
        });
        self.gtk_app.add_action(&open);
        let weak = Rc::downgrade(self);
        let show = gio::SimpleAction::new("show-mail", None);
        show.connect_activate(move |_, _| {
            if let Some(a) = weak.upgrade() {
                a.window.present();
                a.show_mail();
            }
        });
        self.gtk_app.add_action(&show);
    }

    fn install_shortcuts(self: &Rc<Self>) {
        let keys = gtk::EventControllerKey::new();
        keys.set_propagation_phase(gtk::PropagationPhase::Capture);
        let weak = Rc::downgrade(self);
        keys.connect_key_pressed(move |_, key, _, state| {
            let Some(a) = weak.upgrade() else { return glib::Propagation::Proceed };
            let ctrl = state.contains(gdk::ModifierType::CONTROL_MASK);
            if ctrl {
                match key {
                    gdk::Key::n => {
                        a.compose_new();
                        return glib::Propagation::Stop;
                    }
                    gdk::Key::f | gdk::Key::k => {
                        a.show_mail();
                        a.open_search();
                        return glib::Propagation::Stop;
                    }
                    gdk::Key::r => {
                        if a.open_id.get() > 0 {
                            a.reply(a.open_id.get(), false);
                            return glib::Propagation::Stop;
                        }
                    }
                    gdk::Key::comma => {
                        a.open_settings();
                        return glib::Propagation::Stop;
                    }
                    _ => {}
                }
            }
            if key == gdk::Key::F5 {
                a.sync_now();
                return glib::Propagation::Stop;
            }
            glib::Propagation::Proceed
        });
        self.window.add_controller(keys);
    }
}

/// Wo Mail42 seine Daten ablegt (~/.local/share/Mail42, in der Flatpak-Fassung im Sandkasten-Ordner).
fn data_dir(demo: bool) -> std::path::PathBuf {
    let base = glib::user_data_dir().join(if demo { "Mail42-Demo" } else { "Mail42" });
    let _ = std::fs::create_dir_all(&base);
    base
}
