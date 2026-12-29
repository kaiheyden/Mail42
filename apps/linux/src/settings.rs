//! Einstellungen: Aussehen, Konten, Mails, KI und Firmen-Server (MCP), Über Mail42.

use crate::app::App;
use crate::util::*;
use adw::prelude::*;
use gtk::{gio, glib};
use mail42_core::{AiProvider, Density, FontScale, ThemeMode};
use std::rc::Rc;

impl App {
    pub fn open_settings(self: &Rc<Self>) {
        let dialog = adw::PreferencesDialog::new();
        dialog.set_title(&format!("Einstellungen · Mail42 {}", crate::VERSION));
        dialog.set_search_enabled(true);
        dialog.add(&self.page_look());
        dialog.add(&self.page_accounts(&dialog));
        dialog.add(&self.page_ai());
        dialog.add(&self.page_about());
        let weak = Rc::downgrade(self);
        dialog.connect_closed(move |_| {
            if let Some(a) = weak.upgrade() {
                a.apply_theme();
                a.after_change();
            }
        });
        dialog.present(Some(&self.window));
    }

    fn save(self: &Rc<Self>, change: impl FnOnce(&mut mail42_core::AppSettings)) {
        let mut s = self.engine.settings();
        change(&mut s);
        if let Err(e) = self.engine.save_settings(s) {
            self.toast(&plain_error(&e));
        }
        self.apply_theme();
    }

    fn page_look(self: &Rc<Self>) -> adw::PreferencesPage {
        let s = self.engine.settings();
        let page = adw::PreferencesPage::new();
        page.set_title("Aussehen");
        page.set_icon_name(Some("applications-graphics-symbolic"));

        let g = adw::PreferencesGroup::new();
        g.set_title("Aussehen");
        let theme = combo("Design", &["Wie das System", "Hell", "Dunkel"]);
        theme.set_selected(match s.theme_mode {
            ThemeMode::System => 0,
            ThemeMode::Light => 1,
            ThemeMode::Dark => 2,
        });
        let weak = Rc::downgrade(self);
        theme.connect_selected_notify(move |c| {
            if let Some(a) = weak.upgrade() {
                let m = match c.selected() {
                    1 => ThemeMode::Light,
                    2 => ThemeMode::Dark,
                    _ => ThemeMode::System,
                };
                a.save(|s| s.theme_mode = m);
            }
        });
        g.add(&theme);
        let density = combo("Abstand in der Liste", &["Luftig", "Mittel", "Kompakt"]);
        density.set_selected(match s.density {
            Density::Comfortable => 0,
            Density::Medium => 1,
            Density::Compact => 2,
        });
        let weak = Rc::downgrade(self);
        density.connect_selected_notify(move |c| {
            if let Some(a) = weak.upgrade() {
                let d = match c.selected() {
                    1 => Density::Medium,
                    2 => Density::Compact,
                    _ => Density::Comfortable,
                };
                a.save(|s| s.density = d);
            }
        });
        g.add(&density);
        let size = combo("Schriftgröße", &["Klein", "Mittel", "Groß"]);
        size.set_selected(match s.font_scale {
            FontScale::Small => 0,
            FontScale::Medium => 1,
            FontScale::Large => 2,
        });
        let weak = Rc::downgrade(self);
        size.connect_selected_notify(move |c| {
            if let Some(a) = weak.upgrade() {
                let f = match c.selected() {
                    0 => FontScale::Small,
                    2 => FontScale::Large,
                    _ => FontScale::Medium,
                };
                a.save(|s| s.font_scale = f);
            }
        });
        g.add(&size);
        let addresses = switch("Adressen im Mailkopf", "Statt nur Namen auch die Mailadressen zeigen", self.engine.ui_state("header_addresses".into()) == "1");
        let weak = Rc::downgrade(self);
        addresses.connect_active_notify(move |r| {
            if let Some(a) = weak.upgrade() {
                let _ = a.engine.set_ui_state("header_addresses".into(), if r.is_active() { "1" } else { "0" }.into());
            }
        });
        g.add(&addresses);
        page.add(&g);

        let g = adw::PreferencesGroup::new();
        g.set_title("Start");
        let intro = switch("Startbild mit der 42", "Beim Öffnen erst das Startbild zeigen", s.show_intro);
        let weak = Rc::downgrade(self);
        intro.connect_active_notify(move |r| {
            if let Some(a) = weak.upgrade() {
                let on = r.is_active();
                a.save(|s| s.show_intro = on);
            }
        });
        g.add(&intro);
        let fun = switch("Panik-Modus", "Effekte, Spiel und Witze. Aus = Seriös", self.fun.get());
        let weak = Rc::downgrade(self);
        fun.connect_active_notify(move |r| {
            if let Some(a) = weak.upgrade() {
                a.fun.set(r.is_active());
                let _ = a.engine.set_ui_state("fun_mode".into(), if r.is_active() { "1" } else { "0" }.into());
            }
        });
        g.add(&fun);
        page.add(&g);

        let g = adw::PreferencesGroup::new();
        g.set_title("Mails");
        let notify = switch("Hinweis bei neuer Mail", "Meldung des Desktops, wenn eine Mail ankommt", s.notifications);
        let weak = Rc::downgrade(self);
        notify.connect_active_notify(move |r| {
            if let Some(a) = weak.upgrade() {
                let on = r.is_active();
                a.save(|s| s.notifications = on);
            }
        });
        g.add(&notify);
        let undo = adw::SpinRow::with_range(0.0, 30.0, 1.0);
        undo.set_title("Senden rückgängig (Sekunden)");
        undo.set_value(self.engine.undo_send_seconds() as f64);
        let weak = Rc::downgrade(self);
        undo.connect_value_notify(move |r| {
            if let Some(a) = weak.upgrade() {
                let _ = a.engine.set_undo_send_seconds(r.value() as u32);
            }
        });
        g.add(&undo);
        page.add(&g);

        let g = adw::PreferencesGroup::new();
        g.set_title("Signatur");
        g.set_description(Some("Steht unter jeder neuen Mail (für alle Konten, die keine eigene haben)."));
        let view = gtk::TextView::new();
        view.set_wrap_mode(gtk::WrapMode::WordChar);
        view.buffer().set_text(&s.signature);
        view.set_top_margin(8);
        view.set_bottom_margin(8);
        view.set_left_margin(8);
        view.add_css_class("card");
        view.set_size_request(-1, 110);
        let weak = Rc::downgrade(self);
        view.buffer().connect_changed(move |b| {
            if let Some(a) = weak.upgrade() {
                let t = b.text(&b.start_iter(), &b.end_iter(), false).to_string();
                let mut s = a.engine.settings();
                s.signature = t;
                let _ = a.engine.save_settings(s);
            }
        });
        g.add(&view);
        page.add(&g);
        page
    }

    fn page_accounts(self: &Rc<Self>, dialog: &adw::PreferencesDialog) -> adw::PreferencesPage {
        let page = adw::PreferencesPage::new();
        page.set_title("Konten");
        page.set_icon_name(Some("system-users-symbolic"));
        let g = adw::PreferencesGroup::new();
        g.set_title("Konten");
        for acc in self.engine.accounts().unwrap_or_default() {
            let row = adw::ActionRow::new();
            row.set_title(&glib::markup_escape_text(&acc.label));
            row.set_subtitle(&glib::markup_escape_text(&format!("{} · zuletzt {}", acc.email, acc.last_sync_label)));
            let brand = self.engine.account_brand(acc.id).unwrap_or_default();
            row.add_prefix(&brand_mark(&brand, &acc.label, &acc.color, 22));
            row.add_suffix(&gtk::Image::from_icon_name("go-next-symbolic"));
            row.set_activatable(true);
            let weak = Rc::downgrade(self);
            let id = acc.id;
            let d = dialog.clone();
            row.connect_activated(move |_| {
                if let Some(a) = weak.upgrade() {
                    d.close();
                    a.edit_account_dialog(id);
                }
            });
            g.add(&row);
        }
        let add = adw::ActionRow::new();
        add.set_title("Konto hinzufügen");
        add.set_activatable(true);
        add.add_prefix(&gtk::Image::from_icon_name("list-add-symbolic"));
        let weak = Rc::downgrade(self);
        let d = dialog.clone();
        add.connect_activated(move |_| {
            if let Some(a) = weak.upgrade() {
                d.close();
                a.add_account_dialog();
            }
        });
        g.add(&add);
        page.add(&g);

        // Anhänge automatisch ablegen (Google Drive, Ordner, Nextcloud/HiDrive).
        let g = adw::PreferencesGroup::new();
        g.set_title("Anhänge");
        let fs = self.engine.filing_setup();
        let row = adw::ActionRow::new();
        row.set_title("Anhänge ablegen");
        row.set_subtitle(if fs.enabled { "An: legt Anhänge von selbst in Ordner" } else { "Aus" });
        row.add_prefix(&gtk::Image::from_icon_name("folder-remote-symbolic"));
        row.add_suffix(&gtk::Image::from_icon_name("go-next-symbolic"));
        row.set_activatable(true);
        let weak = Rc::downgrade(self);
        let d = dialog.clone();
        row.connect_activated(move |_| {
            if let Some(a) = weak.upgrade() {
                d.close();
                a.open_filing();
            }
        });
        g.add(&row);
        page.add(&g);

        let g = adw::PreferencesGroup::new();
        g.set_title("Gemeinsame Postfächer");
        g.set_description(Some("Dein Name, wenn du eine Mail im gemeinsamen Postfach übernimmst („in Bearbeitung von …“)."));
        let team = adw::EntryRow::new();
        team.set_title("Name im Team");
        team.set_text(&self.engine.team_name());
        team.set_show_apply_button(true);
        let weak = Rc::downgrade(self);
        team.connect_apply(move |r| {
            if let Some(a) = weak.upgrade() {
                let _ = a.engine.set_team_name(r.text().to_string());
            }
        });
        g.add(&team);
        page.add(&g);
        page
    }

    fn page_ai(self: &Rc<Self>) -> adw::PreferencesPage {
        let s = self.engine.settings();
        let setup = self.engine.ai_setup();
        let page = adw::PreferencesPage::new();
        page.set_title("KI");
        page.set_icon_name(Some("starred-symbolic"));

        let g = adw::PreferencesGroup::new();
        g.set_title("Deep Thought");
        g.set_description(Some(&if setup.hint.is_empty() { "Die KI ist ganz abschaltbar. Eigene KI: keine Kosten, Daten bleiben im Haus.".to_string() } else { setup.hint.clone() }));
        let on = switch("KI einschalten", "Zusammenfassen, Antwortvorschläge, Deep Thought", s.ai_enabled);
        let weak = Rc::downgrade(self);
        on.connect_active_notify(move |r| {
            if let Some(a) = weak.upgrade() {
                let v = r.is_active();
                a.save(|s| s.ai_enabled = v);
            }
        });
        g.add(&on);
        let provider = combo("Anbieter", &["Claude", "Eigene KI (lokal)", "OpenAI", "Gemini"]);
        provider.set_selected(match s.ai_provider {
            AiProvider::Claude => 0,
            AiProvider::Local => 1,
            AiProvider::OpenAi => 2,
            AiProvider::Gemini => 3,
        });
        let weak = Rc::downgrade(self);
        provider.connect_selected_notify(move |c| {
            if let Some(a) = weak.upgrade() {
                let p = match c.selected() {
                    1 => AiProvider::Local,
                    2 => AiProvider::OpenAi,
                    3 => AiProvider::Gemini,
                    _ => AiProvider::Claude,
                };
                a.save(|s| s.ai_provider = p);
            }
        });
        g.add(&provider);
        let auto = switch("KI liest von selbst mit", "„Worum geht's“ und Antwortbausteine ohne Klick", self.engine.ai_auto());
        let weak = Rc::downgrade(self);
        auto.connect_active_notify(move |r| {
            if let Some(a) = weak.upgrade() {
                let _ = a.engine.set_ui_state("ai_auto".into(), if r.is_active() { "1" } else { "0" }.into());
            }
        });
        g.add(&auto);
        page.add(&g);

        let g = adw::PreferencesGroup::new();
        g.set_title("Zugänge");
        g.set_description(Some("Schlüssel liegen im Schlüsselbund des Rechners. Leer lassen = unverändert."));
        let claude = adw::PasswordEntryRow::new();
        claude.set_title(if setup.has_claude_key { "Claude-Schlüssel (hinterlegt)" } else { "Claude-Schlüssel" });
        claude.set_show_apply_button(true);
        let local_url = adw::EntryRow::new();
        local_url.set_title("Eigene KI: Adresse (OpenAI-kompatibel)");
        local_url.set_text(&setup.local_url);
        local_url.set_show_apply_button(true);
        let local_model = adw::EntryRow::new();
        local_model.set_title("Eigene KI: Modell");
        local_model.set_text(&setup.local_model);
        local_model.set_show_apply_button(true);
        let apply = {
            let weak = Rc::downgrade(self);
            let (c, u, m) = (claude.clone(), local_url.clone(), local_model.clone());
            move || {
                if let Some(a) = weak.upgrade() {
                    match a.engine.set_ai_setup(u.text().to_string(), m.text().to_string(), String::new(), c.text().to_string()) {
                        Ok(s) => a.toast(if s.ready { "KI bereit." } else { "Gespeichert." }),
                        Err(e) => a.toast(&plain_error(&e)),
                    }
                    c.set_text("");
                }
            }
        };
        let ap = apply.clone();
        claude.connect_apply(move |_| ap());
        let ap = apply.clone();
        local_url.connect_apply(move |_| ap());
        local_model.connect_apply(move |_| apply());
        g.add(&claude);
        g.add(&local_url);
        g.add(&local_model);
        for (name, provider, has, model) in [
            ("OpenAI", AiProvider::OpenAi, setup.has_openai_key, setup.openai_model.clone()),
            ("Gemini", AiProvider::Gemini, setup.has_gemini_key, setup.gemini_model.clone()),
        ] {
            let key = adw::PasswordEntryRow::new();
            key.set_title(&format!("{name}-Schlüssel{}", if has { " (hinterlegt)" } else { "" }));
            key.set_show_apply_button(true);
            let weak = Rc::downgrade(self);
            key.connect_apply(move |k| {
                if let Some(a) = weak.upgrade() {
                    match a.engine.set_ai_cloud(provider, model.clone(), k.text().to_string()) {
                        Ok(_) => a.toast("Gespeichert."),
                        Err(e) => a.toast(&plain_error(&e)),
                    }
                    k.set_text("");
                }
            });
            g.add(&key);
        }
        page.add(&g);

        // Firmen-Server (MCP): Deep Thought liest die Mails über den Server der Firma.
        let mcp = self.engine.mcp_setup();
        let g = adw::PreferencesGroup::new();
        g.set_title("Firmen-Server (MCP)");
        g.set_description(Some(if mcp.signed_in || mcp.has_token { "Verbunden. Deep Thought kann über den Server der Firma auf Mails zugreifen." } else { "Adresse eintragen und anmelden. Die Adresse bleibt nur auf diesem Rechner." }));
        let url = adw::EntryRow::new();
        url.set_title("Adresse des Servers");
        url.set_text(&mcp.url);
        g.add(&url);
        let token = adw::PasswordEntryRow::new();
        token.set_title("Zugangsschlüssel (nur falls der Server keinen Browser-Login hat)");
        g.add(&token);
        let row = hbox(8);
        row.set_margin_top(8);
        let sign_in = gtk::Button::with_label("Anmelden");
        sign_in.add_css_class("suggested-action");
        sign_in.add_css_class("pill");
        let save_token = gtk::Button::with_label("Schlüssel speichern");
        save_token.add_css_class("pill");
        let check = gtk::Button::with_label("Verbindung prüfen");
        check.add_css_class("pill");
        let out = gtk::Button::with_label("Abmelden");
        out.add_css_class("pill");
        row.append(&sign_in);
        row.append(&save_token);
        row.append(&check);
        if mcp.signed_in || mcp.has_token {
            row.append(&out);
        }
        g.add(&row);
        page.add(&g);
        let weak = Rc::downgrade(self);
        let u = url.clone();
        sign_in.connect_clicked(move |_| {
            let Some(a) = weak.upgrade() else { return };
            match a.engine.mcp_sign_in_begin(u.text().to_string()) {
                Ok(link) => {
                    gtk::UriLauncher::new(&link).launch(Some(&a.window), None::<&gio::Cancellable>, |_| {});
                    a.toast("Bitte im Browser anmelden …");
                    let engine = a.engine.clone();
                    let a2 = a.clone();
                    bg(move || engine.mcp_sign_in_finish(), move |r| {
                        a2.toast(&match r { Ok(_) => "Mit dem Firmen-Server verbunden.".into(), Err(e) => plain_error(&e) });
                    });
                }
                Err(e) => a.toast(&plain_error(&e)),
            }
        });
        let weak = Rc::downgrade(self);
        let (u, t) = (url.clone(), token.clone());
        save_token.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.toast(&match a.engine.set_mcp_setup(u.text().to_string(), t.text().to_string()) {
                    Ok(_) => "Gespeichert.".into(),
                    Err(e) => plain_error(&e),
                });
                t.set_text("");
            }
        });
        let weak = Rc::downgrade(self);
        check.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                let engine = a.engine.clone();
                let a2 = a.clone();
                bg(move || engine.mcp_check(), move |r| a2.toast(&match r { Ok(t) => t, Err(e) => plain_error(&e) }));
            }
        });
        let weak = Rc::downgrade(self);
        out.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.engine.mcp_sign_out();
                a.toast("Abgemeldet.");
            }
        });
        page
    }

    fn page_about(self: &Rc<Self>) -> adw::PreferencesPage {
        let page = adw::PreferencesPage::new();
        page.set_title("Über");
        page.set_icon_name(Some("help-about-symbolic"));
        let g = adw::PreferencesGroup::new();
        let status = adw::StatusPage::new();
        status.set_title("Mail42");
        status.set_description(Some(&format!(
            "Version {} für Linux\nDie Antwort auf die Frage nach Mails, dem Universum und dem ganzen Rest.\n\nDaten: {}",
            crate::VERSION,
            self.engine.data_dir()
        )));
        let mark = brand_mark("mail42", "", "", 96);
        mark.set_halign(gtk::Align::Center);
        status.set_child(Some(&mark));
        g.add(&status);
        page.add(&g);
        page
    }
}

fn combo(title: &str, items: &[&str]) -> adw::ComboRow {
    let row = adw::ComboRow::new();
    row.set_title(title);
    row.set_model(Some(&gtk::StringList::new(items)));
    row
}

fn switch(title: &str, subtitle: &str, on: bool) -> adw::SwitchRow {
    let row = adw::SwitchRow::new();
    row.set_title(title);
    row.set_subtitle(subtitle);
    row.set_active(on);
    row
}
