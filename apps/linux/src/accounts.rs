//! Konto hinzufügen (Passwort oder Anmeldung über Google/Microsoft) und Konto bearbeiten.

use crate::app::App;
use crate::util::*;
use adw::prelude::*;
use gtk::gio;
use mail42_core::{ImapAccountSettings, OAuthProvider, Security};
use std::rc::Rc;

impl App {
    pub fn add_account_dialog(self: &Rc<Self>) {
        let dialog = adw::Dialog::new();
        dialog.set_title("Konto hinzufügen");
        dialog.set_content_width(520);
        dialog.set_content_height(680);
        let tv = adw::ToolbarView::new();
        tv.add_top_bar(&adw::HeaderBar::new());
        let page = adw::PreferencesPage::new();

        let intro = adw::PreferencesGroup::new();
        intro.set_description(Some("Mail42 holt die Mails direkt von deinem Mailserver (IMAP). Das Passwort liegt im Schlüsselbund des Rechners, nie bei uns."));
        let email = adw::EntryRow::new();
        email.set_title("E-Mail-Adresse");
        let name = adw::EntryRow::new();
        name.set_title("Dein Name (für Absender)");
        let password = adw::PasswordEntryRow::new();
        password.set_title("Passwort");
        intro.add(&email);
        intro.add(&name);
        intro.add(&password);
        page.add(&intro);

        // Anmeldung über Google oder Microsoft (nur wenn die App dafür eingerichtet ist).
        let setups = self.engine.oauth_setups();
        let oauth = adw::PreferencesGroup::new();
        oauth.set_title("Oder ohne Passwort anmelden");
        let mut has_oauth = false;
        for s in setups.iter().filter(|s| !s.client_id.is_empty() || s.built_in) {
            has_oauth = true;
            let row = adw::ActionRow::new();
            row.set_title(&format!("Mit {} anmelden", s.name));
            row.set_activatable(true);
            row.add_suffix(&gtk::Image::from_icon_name("go-next-symbolic"));
            let provider = s.provider;
            let weak = Rc::downgrade(self);
            let (e, n, d) = (email.clone(), name.clone(), dialog.clone());
            row.connect_activated(move |_| {
                if let Some(a) = weak.upgrade() {
                    a.oauth_sign_in(provider, e.text().to_string(), n.text().to_string(), &d);
                }
            });
            oauth.add(&row);
        }
        if has_oauth {
            page.add(&oauth);
        }

        // Server (vorausgefüllt aus der Adresse)
        let server = adw::PreferencesGroup::new();
        server.set_title("Server");
        server.set_description(Some("Meist automatisch richtig. Nur ändern, wenn dein Anbieter andere Werte nennt."));
        let exp = adw::ExpanderRow::new();
        exp.set_title("Servereinstellungen");
        let imap_host = adw::EntryRow::new();
        imap_host.set_title("Posteingang (IMAP-Server)");
        let imap_port = adw::EntryRow::new();
        imap_port.set_title("IMAP-Port");
        let smtp_host = adw::EntryRow::new();
        smtp_host.set_title("Postausgang (SMTP-Server)");
        let smtp_port = adw::EntryRow::new();
        smtp_port.set_title("SMTP-Port");
        let user = adw::EntryRow::new();
        user.set_title("Benutzername");
        for r in [&imap_host, &imap_port, &smtp_host, &smtp_port, &user] {
            exp.add_row(r);
        }
        server.add(&exp);
        page.add(&server);

        let engine = self.engine.clone();
        let (ih, ip, sh, spp, u) = (imap_host.clone(), imap_port.clone(), smtp_host.clone(), smtp_port.clone(), user.clone());
        email.connect_changed(move |e| {
            let s = engine.suggest_settings(e.text().to_string());
            ih.set_text(&s.imap_host);
            ip.set_text(&s.imap_port.to_string());
            sh.set_text(&s.smtp_host);
            spp.set_text(&s.smtp_port.to_string());
            u.set_text(&s.username);
        });

        let go = adw::PreferencesGroup::new();
        let add = gtk::Button::with_label("Konto hinzufügen");
        add.add_css_class("suggested-action");
        add.add_css_class("pill");
        add.set_halign(gtk::Align::Center);
        let spinner = gtk::Spinner::new();
        spinner.start();
        spinner.set_visible(false);
        let status = label("", &["dim-label"]);
        status.set_wrap(true);
        status.set_halign(gtk::Align::Center);
        let gb = vbox(10);
        gb.append(&add);
        gb.append(&spinner);
        gb.append(&status);
        go.add(&gb);
        page.add(&go);

        let demo = adw::PreferencesGroup::new();
        let demo_btn = gtk::Button::with_label("Erst mal mit dem Demo-Postfach ausprobieren");
        demo_btn.add_css_class("flat");
        demo.add(&demo_btn);
        if self.engine.accounts().map(|a| a.is_empty()).unwrap_or(true) {
            page.add(&demo);
        }
        let weak = Rc::downgrade(self);
        let d = dialog.clone();
        demo_btn.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                let _ = a.engine.add_demo_account();
                d.close();
                a.show_mail();
            }
        });

        let weak = Rc::downgrade(self);
        let d = dialog.clone();
        add.connect_clicked(move |b| {
            let Some(a) = weak.upgrade() else { return };
            let port = |e: &adw::EntryRow, def: u16| e.text().trim().parse::<u16>().unwrap_or(def);
            let ip_n = port(&imap_port, 993);
            let sp_n = port(&smtp_port, 587);
            let settings = ImapAccountSettings {
                name: name.text().to_string(),
                email: email.text().trim().to_string(),
                imap_host: imap_host.text().trim().to_string(),
                imap_port: ip_n,
                imap_security: if ip_n == 143 { Security::StartTls } else { Security::Tls },
                username: user.text().trim().to_string(),
                password: password.text().to_string(),
                smtp_host: smtp_host.text().trim().to_string(),
                smtp_port: sp_n,
                smtp_security: if sp_n == 465 { Security::Tls } else { Security::StartTls },
            };
            b.set_sensitive(false);
            spinner.set_visible(true);
            status.set_label("Verbindung wird geprüft …");
            let engine = a.engine.clone();
            let (b, sp, st, d, a2) = (b.clone(), spinner.clone(), status.clone(), d.clone(), a.clone());
            bg(move || engine.add_imap_account(settings), move |r| {
                b.set_sensitive(true);
                sp.set_visible(false);
                match r {
                    Ok(_) => {
                        d.close();
                        a2.toast("Konto eingerichtet. Mails werden abgeholt …");
                        a2.account_added();
                    }
                    Err(e) => st.set_label(&plain_error(&e)),
                }
            });
        });

        tv.set_content(Some(&page));
        dialog.set_child(Some(&tv));
        dialog.present(Some(&self.window));
    }

    fn account_added(self: &Rc<Self>) {
        *self.mailbox.borrow_mut() = "all-inboxes".into();
        self.show_mail();
        // Beim ersten Konto startet hier auch der Abgleich im Hintergrund (sonst nur abholen).
        self.start_background_sync();
        self.sync_now();
    }

    fn oauth_sign_in(self: &Rc<Self>, provider: OAuthProvider, email: String, name: String, parent: &adw::Dialog) {
        let email = email.trim().to_string();
        let url = match self.engine.oauth_begin(provider, email.clone()) {
            Ok(u) => u,
            Err(e) => {
                self.toast(&plain_error(&e));
                return;
            }
        };
        gtk::UriLauncher::new(&url).launch(Some(&self.window), None::<&gio::Cancellable>, |_| {});
        let wait = adw::AlertDialog::new(
            Some("Im Browser anmelden"),
            Some("Bitte im Browser anmelden und Mail42 den Zugriff erlauben. Danach geht es hier von selbst weiter."),
        );
        wait.add_response("cancel", "Abbrechen");
        wait.set_close_response("cancel");
        let weak = Rc::downgrade(self);
        wait.connect_response(Some("cancel"), move |_, _| {
            if let Some(a) = weak.upgrade() {
                a.engine.oauth_cancel();
            }
        });
        wait.present(Some(&self.window));
        let engine = self.engine.clone();
        let a = self.clone();
        let (w, p) = (wait.clone(), parent.clone());
        bg(move || engine.oauth_finish(name, email), move |r| {
            w.close();
            match r {
                Ok(_) => {
                    p.close();
                    a.toast("Angemeldet. Mails werden abgeholt …");
                    a.account_added();
                }
                Err(e) => a.toast(&plain_error(&e)),
            }
        });
    }

    /// Konto bearbeiten: Name, Server, Passwort, Entfernen.
    pub fn edit_account_dialog(self: &Rc<Self>, account_id: i64) {
        let Ok(s) = self.engine.account_settings(account_id) else { return };
        let acc = self.engine.accounts().unwrap_or_default().into_iter().find(|a| a.id == account_id);
        let dialog = adw::Dialog::new();
        dialog.set_title("Konto bearbeiten");
        dialog.set_content_width(520);
        dialog.set_content_height(680);
        let tv = adw::ToolbarView::new();
        tv.add_top_bar(&adw::HeaderBar::new());
        let page = adw::PreferencesPage::new();
        let g = adw::PreferencesGroup::new();
        let label_row = adw::EntryRow::new();
        label_row.set_title("Anzeigename des Kontos");
        label_row.set_text(&acc.as_ref().map(|a| a.label.clone()).unwrap_or_default());
        let name = adw::EntryRow::new();
        name.set_title("Dein Name (für Absender)");
        name.set_text(&s.name);
        g.add(&label_row);
        g.add(&name);
        page.add(&g);
        let sg = adw::PreferencesGroup::new();
        sg.set_title("Server");
        let rows: Vec<(adw::EntryRow, String)> = vec![
            ("IMAP-Server", s.imap_host.clone()),
            ("IMAP-Port", s.imap_port.to_string()),
            ("SMTP-Server", s.smtp_host.clone()),
            ("SMTP-Port", s.smtp_port.to_string()),
            ("Benutzername", s.username.clone()),
        ]
        .into_iter()
        .map(|(t, v)| {
            let r = adw::EntryRow::new();
            r.set_title(t);
            r.set_text(&v);
            sg.add(&r);
            (r, v)
        })
        .collect();
        let password = adw::PasswordEntryRow::new();
        password.set_title("Neues Passwort (leer = unverändert)");
        sg.add(&password);
        page.add(&sg);

        let bg_g = adw::PreferencesGroup::new();
        let save = gtk::Button::with_label("Speichern");
        save.add_css_class("suggested-action");
        save.add_css_class("pill");
        save.set_halign(gtk::Align::Center);
        let remove = gtk::Button::with_label("Konto entfernen");
        remove.add_css_class("destructive-action");
        remove.add_css_class("pill");
        remove.set_halign(gtk::Align::Center);
        let status = label("", &["dim-label"]);
        status.set_wrap(true);
        let b = vbox(10);
        b.append(&save);
        b.append(&status);
        b.append(&remove);
        bg_g.add(&b);
        page.add(&bg_g);
        tv.set_content(Some(&page));
        dialog.set_child(Some(&tv));

        let weak = Rc::downgrade(self);
        let d = dialog.clone();
        let st = status.clone();
        save.connect_clicked(move |_| {
            let Some(a) = weak.upgrade() else { return };
            let _ = a.engine.set_account_look(account_id, label_row.text().to_string(), acc.as_ref().map(|x| x.logo.clone()).unwrap_or_default());
            let port = |i: usize, def: u16| rows[i].0.text().trim().parse::<u16>().unwrap_or(def);
            let changed = rows.iter().any(|(r, v)| r.text() != v.as_str()) || !password.text().is_empty() || name.text() != s.name.as_str();
            if !changed {
                d.close();
                a.refresh_sidebar();
                return;
            }
            let ip = port(1, 993);
            let sp = port(3, 587);
            let new = ImapAccountSettings {
                name: name.text().to_string(),
                email: s.email.clone(),
                imap_host: rows[0].0.text().trim().to_string(),
                imap_port: ip,
                imap_security: if ip == 143 { Security::StartTls } else { s.imap_security },
                username: rows[4].0.text().trim().to_string(),
                password: password.text().to_string(),
                smtp_host: rows[2].0.text().trim().to_string(),
                smtp_port: sp,
                smtp_security: if sp == 465 { Security::Tls } else if sp == 587 { Security::StartTls } else { s.smtp_security },
            };
            let engine = a.engine.clone();
            let (d2, st2, a2) = (d.clone(), st.clone(), a.clone());
            st.set_label("Wird geprüft …");
            bg(move || engine.update_imap_account(account_id, new), move |r| match r {
                Ok(()) => {
                    d2.close();
                    a2.toast("Konto gespeichert.");
                    a2.sync_now();
                }
                Err(e) => st2.set_label(&plain_error(&e)),
            });
        });
        let weak = Rc::downgrade(self);
        let d = dialog.clone();
        remove.connect_clicked(move |_| {
            let Some(a) = weak.upgrade() else { return };
            let ask = adw::AlertDialog::new(Some("Konto entfernen?"), Some("Die Mails bleiben auf dem Server. Mail42 vergisst nur das Konto auf diesem Rechner."));
            ask.add_response("cancel", "Abbrechen");
            ask.add_response("remove", "Entfernen");
            ask.set_response_appearance("remove", adw::ResponseAppearance::Destructive);
            let (a2, d2) = (a.clone(), d.clone());
            ask.connect_response(Some("remove"), move |_, _| {
                match a2.engine.remove_account(account_id) {
                    Ok(()) => {
                        d2.close();
                        *a2.mailbox.borrow_mut() = "all-inboxes".into();
                        a2.after_change();
                    }
                    Err(e) => a2.toast(&plain_error(&e)),
                }
            });
            ask.present(Some(&d));
        });
        dialog.present(Some(&self.window));
    }
}
