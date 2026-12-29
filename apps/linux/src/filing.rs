//! Anhänge automatisch ablegen (wie Android FilingScreen, Kai 13.12. und 28.12.2026):
//! Google Drive, ein Ordner auf dem Rechner und/oder Nextcloud/HiDrive über WebDAV.
//! Ein Schalter, das Ziel, und nur wenn nötig eine Frage („Neuer Ordner …?“).
//! Mail42 legt je Konto einen Ordner unter „Mail42“ an, darunter nach Inhalt sortiert.

use crate::app::App;
use crate::util::*;
use adw::prelude::*;
use gtk::{gio, glib};
use mail42_core::{FiledItem, FilingOverview, FilingPlan};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

const BLUE: &str = "#58B4FF";
const ACHTUNG: &str = "#FF7A1A";

pub struct FilingUi {
    dialog: adw::Dialog,
    content: gtk::Box,
    range: Cell<i64>,
    plan: RefCell<Option<FilingPlan>>,
    scanning: Cell<bool>,
    scan_line: RefCell<String>,
}

impl App {
    /// Läuft nach jedem Abgleich im Hintergrund: legt neue Anhänge ab.
    pub fn run_filing(self: &Rc<Self>) {
        if self.filing_running.replace(true) {
            return;
        }
        let engine = self.engine.clone();
        let a = self.clone();
        bg(
            move || {
                if !engine.filing_setup().enabled {
                    return engine.filing_hint();
                }
                for _ in 0..40 {
                    let st = engine.filing_step(5);
                    if !st.more {
                        break;
                    }
                }
                engine.filing_hint()
            },
            move |hint| {
                a.filing_running.set(false);
                a.show_filing_hint(&hint);
                a.filing_reload();
            },
        );
    }

    pub fn show_filing_hint(self: &Rc<Self>, hint: &str) {
        let ui = self.mail.borrow();
        let Some(ui) = ui.as_ref() else { return };
        ui.filing_hint_label.set_label(hint);
        ui.filing_hint.set_reveal_child(!hint.is_empty());
    }

    /// „Anhänge ablegen“ öffnen.
    pub fn open_filing(self: &Rc<Self>) {
        let dialog = adw::Dialog::new();
        dialog.set_title("Anhänge ablegen");
        dialog.set_content_width(560);
        dialog.set_content_height(720);
        let tv = adw::ToolbarView::new();
        tv.add_top_bar(&adw::HeaderBar::new());
        let sc = gtk::ScrolledWindow::new();
        sc.set_hscrollbar_policy(gtk::PolicyType::Never);
        sc.set_vexpand(true);
        let content = vbox(12);
        content.set_margin_start(18);
        content.set_margin_end(18);
        content.set_margin_top(6);
        content.set_margin_bottom(24);
        sc.set_child(Some(&content));
        tv.set_content(Some(&sc));
        dialog.set_child(Some(&tv));
        *self.filing.borrow_mut() = Some(Rc::new(FilingUi {
            dialog: dialog.clone(),
            content,
            range: Cell::new(365),
            plan: RefCell::new(None),
            scanning: Cell::new(false),
            scan_line: RefCell::new(String::new()),
        }));
        let weak = Rc::downgrade(self);
        dialog.connect_closed(move |_| {
            if let Some(a) = weak.upgrade() {
                if let Some(f) = a.filing.borrow_mut().take() {
                    if f.plan.borrow().is_some() || f.scanning.get() {
                        let _ = a.engine.filing_scan_cancel();
                    }
                }
            }
        });
        self.filing_reload();
        dialog.present(Some(&self.window));
    }

    /// Inhalt neu aufbauen (nur wenn der Dialog offen ist).
    pub fn filing_reload(self: &Rc<Self>) {
        if self.filing.borrow().is_none() {
            return;
        }
        let engine = self.engine.clone();
        let a = self.clone();
        bg(move || engine.filing_overview(), move |o| a.filing_render(o));
    }

    fn filing_changed(self: &Rc<Self>) {
        self.filing_reload();
        self.run_filing();
    }

    fn set_filing(self: &Rc<Self>, enabled: Option<bool>, drive: Option<bool>, local: Option<bool>, path: Option<String>) {
        let s = self.engine.filing_setup();
        let r = self.engine.set_filing(
            enabled.unwrap_or(s.enabled),
            drive.unwrap_or(s.drive_on),
            local.unwrap_or(s.local_on),
            path.unwrap_or(s.local_path),
        );
        if let Err(e) = r {
            self.toast(&plain_error(&e));
        }
        self.filing_changed();
    }

    fn filing_render(self: &Rc<Self>, o: FilingOverview) {
        let Some(f) = self.filing.borrow().clone() else { return };
        clear(&f.content);
        let s = o.setup.clone();
        let c = &f.content;

        let intro = label(
            "Mail42 legt Anhänge von selbst in passende Ordner, zum Beispiel Rechnungen je Projekt. Je Konto gibt es einen eigenen Ordner unter „Mail42“. Gefragt wird nur bei einem ganz neuen Ordner. Der Anhang bleibt immer auch in der Mail.",
            &["dim-label"],
        );
        intro.set_wrap(true);
        c.append(&intro);

        // Ein Schalter.
        let g = adw::PreferencesGroup::new();
        let row = adw::SwitchRow::new();
        row.set_title("Automatisch ablegen");
        row.set_subtitle(if s.enabled {
            if s.ai_ready { "Die KI ordnet ein" } else { "Ordnet nach Stichwörtern ein, mit KI genauer" }
        } else {
            "Aus"
        });
        row.set_active(s.enabled);
        let has_target = (s.drive_connected && s.drive_on) || (s.local_on && !s.local_path.is_empty()) || (s.dav_connected && s.dav_on);
        let weak = Rc::downgrade(self);
        row.connect_active_notify(move |r| {
            let Some(a) = weak.upgrade() else { return };
            if r.is_active() && !has_target {
                r.set_active(false);
                a.ask_where();
            } else {
                a.set_filing(Some(r.is_active()), None, None, None);
            }
        });
        g.add(&row);
        c.append(&g);

        if !o.problem.is_empty() && s.enabled {
            let line = hbox(8);
            let l = label(&o.problem, &[]);
            l.set_wrap(true);
            l.set_hexpand(true);
            l.set_markup(&format!("<span foreground=\"{ACHTUNG}\">{}</span>", glib::markup_escape_text(&o.problem)));
            line.append(&l);
            if o.problem.contains("verbinden") && !self.drive_waiting.get() {
                let b = text_button("Neu verbinden", &["flat"]);
                let weak = Rc::downgrade(self);
                let cloud = o.problem.contains("Cloud");
                b.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        if cloud { a.dav_dialog() } else { a.connect_drive() }
                    }
                });
                line.append(&b);
            }
            c.append(&line);
        }

        // Wohin
        let g = adw::PreferencesGroup::new();
        g.set_title("Wohin");
        // Google Drive
        let drive = adw::ActionRow::new();
        drive.set_title("Google Drive");
        drive.set_subtitle(&if self.drive_waiting.get() {
            "Warte auf die Anmeldung im Browser …".to_string()
        } else if s.drive_connected {
            format!("Ordner „Mail42“{}", if s.drive_email.is_empty() { String::new() } else { format!(" · {}", s.drive_email) })
        } else {
            "Noch nicht verbunden".into()
        });
        if s.drive_connected {
            let sw = gtk::Switch::new();
            sw.set_valign(gtk::Align::Center);
            sw.set_active(s.drive_on);
            let weak = Rc::downgrade(self);
            sw.connect_active_notify(move |sw| {
                if let Some(a) = weak.upgrade() {
                    a.set_filing(None, Some(sw.is_active()), None, None);
                }
            });
            drive.add_suffix(&sw);
            let x = text_button("Trennen", &["flat", "dim-label"]);
            x.set_valign(gtk::Align::Center);
            let weak = Rc::downgrade(self);
            x.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    a.engine.filing_drive_disconnect();
                    a.filing_changed();
                }
            });
            drive.add_suffix(&x);
        } else if self.drive_waiting.get() {
            let b = text_button("Abbrechen", &["flat"]);
            b.set_valign(gtk::Align::Center);
            let weak = Rc::downgrade(self);
            b.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    a.engine.filing_drive_cancel();
                    a.drive_waiting.set(false);
                    a.filing_reload();
                }
            });
            drive.add_suffix(&b);
        } else {
            let b = text_button("Verbinden", &["flat", "m42-link"]);
            b.set_valign(gtk::Align::Center);
            let weak = Rc::downgrade(self);
            b.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    a.connect_drive();
                }
            });
            drive.add_suffix(&b);
        }
        g.add(&drive);

        // Ordner auf dem Rechner
        let local = adw::ActionRow::new();
        local.set_title("Ordner auf dem Rechner");
        local.set_subtitle(&if s.local_path.is_empty() { "Zum Beispiel Dokumente › Mail42".to_string() } else { pretty_path(&s.local_path) });
        if !s.local_path.is_empty() {
            let sw = gtk::Switch::new();
            sw.set_valign(gtk::Align::Center);
            sw.set_active(s.local_on);
            let weak = Rc::downgrade(self);
            sw.connect_active_notify(move |sw| {
                if let Some(a) = weak.upgrade() {
                    a.set_filing(None, None, Some(sw.is_active()), None);
                }
            });
            local.add_suffix(&sw);
        }
        let pick = text_button(if s.local_path.is_empty() { "Ordner wählen" } else { "Ändern" }, &["flat", "m42-link"]);
        pick.set_valign(gtk::Align::Center);
        let weak = Rc::downgrade(self);
        pick.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.pick_filing_folder(false);
            }
        });
        local.add_suffix(&pick);
        g.add(&local);

        // Nextcloud · HiDrive
        let dav = adw::ActionRow::new();
        dav.set_title("Nextcloud · HiDrive");
        dav.set_subtitle(&if s.dav_connected { format!("Ordner „Mail42“ · {}", host_of(&s.dav_url)) } else { "Eigene Cloud über WebDAV".into() });
        if s.dav_connected {
            let sw = gtk::Switch::new();
            sw.set_valign(gtk::Align::Center);
            sw.set_active(s.dav_on);
            let weak = Rc::downgrade(self);
            sw.connect_active_notify(move |sw| {
                if let Some(a) = weak.upgrade() {
                    if let Err(e) = a.engine.set_filing_dav(sw.is_active()) {
                        a.toast(&plain_error(&e));
                    }
                    a.filing_changed();
                }
            });
            dav.add_suffix(&sw);
            let x = text_button("Trennen", &["flat", "dim-label"]);
            x.set_valign(gtk::Align::Center);
            let weak = Rc::downgrade(self);
            x.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    a.engine.filing_dav_disconnect();
                    a.filing_changed();
                }
            });
            dav.add_suffix(&x);
        } else {
            let b = text_button("Verbinden", &["flat", "m42-link"]);
            b.set_valign(gtk::Align::Center);
            let weak = Rc::downgrade(self);
            b.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    a.dav_dialog();
                }
            });
            dav.add_suffix(&b);
        }
        g.add(&dav);
        c.append(&g);
        let note = label("OneDrive und Dropbox gehen über deren Ordner auf dem Rechner.", &["dim-label", "caption"]);
        note.set_wrap(true);
        c.append(&note);

        // Die einzige Frage: ein ganz neuer Hauptordner.
        for w in &o.waiting {
            let card = vbox(6);
            card.add_css_class("card");
            card.set_margin_top(4);
            let inner = vbox(4);
            inner.set_margin_start(14);
            inner.set_margin_end(14);
            inner.set_margin_top(12);
            inner.set_margin_bottom(12);
            let t = label(&format!("Neuer Ordner „{}“?", w.category), &["heading"]);
            inner.append(&t);
            let d = label(
                &format!("{}, z. B. {}", if w.count == 1 { "1 Datei wartet".to_string() } else { format!("{} Dateien warten", w.count) }, w.examples.join(", ")),
                &["dim-label"],
            );
            d.set_wrap(true);
            inner.append(&d);
            let row = hbox(8);
            row.set_margin_top(6);
            for (text, yes) in [("Anlegen", true), ("Nein, Sonstiges", false)] {
                let b = text_button(text, if yes { &["suggested-action", "m42-pill"][..] } else { &["m42-pill"][..] });
                let weak = Rc::downgrade(self);
                let cat = w.category.clone();
                b.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        if let Err(e) = a.engine.filing_answer(cat.clone(), yes) {
                            a.toast(&plain_error(&e));
                        }
                        a.filing_changed();
                    }
                });
                row.append(&b);
            }
            inner.append(&row);
            card.append(&inner);
            c.append(&card);
        }

        self.old_attachments(&f);

        if !o.recent.is_empty() {
            let g = adw::PreferencesGroup::new();
            g.set_title(&format!("Zuletzt abgelegt{}", if o.filed > 0 { format!(" · {}", o.filed) } else { String::new() }));
            for it in &o.recent {
                g.add(&self.filed_row(it));
            }
            c.append(&g);
        }
        if o.queued > 0 {
            c.append(&label(&format!("{} warten auf das Hochladen, z. B. bis wieder Netz da ist.", o.queued), &["dim-label", "caption"]));
        }
        if !s.categories.is_empty() {
            let l = label(&format!("Ordner: {}", s.categories.join(" · ")), &["dim-label", "caption"]);
            l.set_wrap(true);
            c.append(&l);
        }
    }

    fn filed_row(self: &Rc<Self>, it: &FiledItem) -> adw::ExpanderRow {
        let row = adw::ExpanderRow::new();
        row.set_title(&glib::markup_escape_text(&it.name));
        row.set_subtitle(&glib::markup_escape_text(&if it.state == "error" { "Ging nicht, wird nicht mehr versucht".to_string() } else { format!("{} · {}", it.place, it.date_label) }));
        let icon = gtk::Image::from_icon_name(if it.state == "error" { "dialog-warning-symbolic" } else { "folder-remote-symbolic" });
        row.add_prefix(&icon);
        let why = adw::ActionRow::new();
        why.set_title(&glib::markup_escape_text(if it.reason.is_empty() { "Abgelegt" } else { &it.reason }));
        why.add_css_class("dim-label");
        row.add_row(&why);
        let actions = hbox(4);
        actions.set_margin_start(8);
        actions.set_margin_top(4);
        actions.set_margin_bottom(4);
        if !it.drive_link.is_empty() || !it.local_path.is_empty() {
            let b = text_button("Öffnen", &["flat", "m42-link"]);
            let (link, path) = (it.drive_link.clone(), it.local_path.clone());
            let weak = Rc::downgrade(self);
            b.connect_clicked(move |_| {
                let Some(a) = weak.upgrade() else { return };
                if !link.is_empty() {
                    gtk::UriLauncher::new(&link).launch(Some(&a.window), None::<&gio::Cancellable>, |_| {});
                } else {
                    gtk::FileLauncher::new(Some(&gio::File::for_path(&path))).launch(Some(&a.window), None::<&gio::Cancellable>, |_| {});
                }
            });
            actions.append(&b);
        }
        let b = text_button("Zur Mail", &["flat", "m42-link"]);
        let mid = it.message_id;
        let weak = Rc::downgrade(self);
        b.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                if let Some(f) = a.filing.borrow().as_ref() {
                    f.dialog.close();
                }
                a.show_mail();
                a.open_message(mid);
            }
        });
        actions.append(&b);
        let b = text_button("Verschieben", &["flat", "m42-link"]);
        let item = it.clone();
        let weak = Rc::downgrade(self);
        b.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.filing_move_dialog(item.clone());
            }
        });
        actions.append(&b);
        let b = text_button("Rückgängig", &["flat"]);
        let id = it.id;
        let weak = Rc::downgrade(self);
        b.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.filing_undo(id);
            }
        });
        actions.append(&b);
        let holder = adw::PreferencesRow::new();
        holder.set_activatable(false);
        holder.set_child(Some(&actions));
        row.add_row(&holder);
        row
    }

    /// Abgelegt-Marke neben einer Anhang-Kachel: ein Klick zeigt, wo die Datei liegt.
    pub fn filed_badge(self: &Rc<Self>, item: FiledItem) -> gtk::Widget {
        let mb = gtk::MenuButton::new();
        mb.set_icon_name("folder-remote-symbolic");
        mb.add_css_class("flat");
        mb.set_valign(gtk::Align::Center);
        mb.set_opacity(if item.state == "done" { 1.0 } else { 0.5 });
        let text = if item.state == "done" {
            format!("Abgelegt in {}", item.place)
        } else if item.state == "wait" {
            format!("Wartet auf ein Ja zum Ordner „{}“", item.folder.split('/').next().unwrap_or(""))
        } else {
            format!("Wird abgelegt in {}", item.folder.replace('/', " › "))
        };
        mb.set_tooltip_text(Some(&text));
        let pop = gtk::Popover::new();
        let bx = vbox(2);
        bx.set_margin_top(8);
        bx.set_margin_bottom(8);
        bx.set_margin_start(6);
        bx.set_margin_end(6);
        let t = label(&text, &["dim-label"]);
        t.set_wrap(true);
        t.set_max_width_chars(36);
        t.set_margin_start(6);
        t.set_margin_bottom(4);
        bx.append(&t);
        let mut entries: Vec<(&str, u8)> = Vec::new();
        if !item.drive_link.is_empty() || !item.local_path.is_empty() {
            entries.push(("Öffnen", 0));
        }
        entries.push(("Woanders ablegen", 1));
        entries.push(("Rückgängig", 2));
        for (title, what) in entries {
            let b = text_button(title, &["flat"]);
            b.child().and_downcast::<gtk::Label>().map(|l| l.set_xalign(0.0));
            let weak = Rc::downgrade(self);
            let (p2, it) = (pop.clone(), item.clone());
            b.connect_clicked(move |_| {
                p2.popdown();
                let Some(a) = weak.upgrade() else { return };
                match what {
                    0 if !it.drive_link.is_empty() => gtk::UriLauncher::new(&it.drive_link).launch(Some(&a.window), None::<&gio::Cancellable>, |_| {}),
                    0 => gtk::FileLauncher::new(Some(&gio::File::for_path(&it.local_path))).launch(Some(&a.window), None::<&gio::Cancellable>, |_| {}),
                    1 => a.filing_move_dialog(it.clone()),
                    _ => a.filing_undo(it.id),
                }
            });
            bx.append(&b);
        }
        pop.set_child(Some(&bx));
        mb.set_popover(Some(&pop));
        mb.upcast()
    }

    pub fn filing_undo(self: &Rc<Self>, id: i64) {
        match self.engine.filing_undo(id) {
            Ok(()) => self.toast("Ablage zurückgenommen. Der Anhang bleibt in der Mail."),
            Err(e) => self.toast(&plain_error(&e)),
        }
        self.filing_changed();
    }

    /// Ordner wählen: vorhandene oder einen neuen eintippen („Auto/Werkstatt“).
    pub fn filing_move_dialog(self: &Rc<Self>, item: FiledItem) {
        let dialog = adw::AlertDialog::new(Some(&format!("„{}“ ablegen in", item.name)), None);
        let bx = vbox(4);
        let list = gtk::ListBox::new();
        list.add_css_class("boxed-list");
        for f in self.engine.filing_folders() {
            let r = adw::ActionRow::new();
            r.set_title(&glib::markup_escape_text(&f.replace('/', " › ")));
            r.set_widget_name(&f);
            r.set_activatable(f != item.folder);
            if f == item.folder {
                r.add_suffix(&gtk::Image::from_icon_name("object-select-symbolic"));
            }
            list.append(&r);
        }
        let sc = gtk::ScrolledWindow::new();
        sc.set_max_content_height(320);
        sc.set_propagate_natural_height(true);
        sc.set_child(Some(&list));
        bx.append(&sc);
        let entry = gtk::Entry::new();
        entry.set_placeholder_text(Some("Neuer Ordner, z. B. Auto/Werkstatt"));
        entry.set_margin_top(8);
        bx.append(&entry);
        dialog.set_extra_child(Some(&bx));
        dialog.add_response("cancel", "Abbrechen");
        dialog.add_response("ok", "Ablegen");
        dialog.set_response_appearance("ok", adw::ResponseAppearance::Suggested);
        let picked: Rc<RefCell<String>> = Rc::new(RefCell::new(String::new()));
        let weak = Rc::downgrade(self);
        let (d2, p2, id) = (dialog.clone(), picked.clone(), item.id);
        list.connect_row_activated(move |_, r| {
            *p2.borrow_mut() = r.widget_name().to_string();
            d2.close();
            if let Some(a) = weak.upgrade() {
                a.filing_move(id, r.widget_name().to_string());
            }
        });
        let weak = Rc::downgrade(self);
        dialog.connect_response(None, move |_, resp| {
            if resp == "ok" {
                let t = entry.text().trim().to_string();
                if !t.is_empty() {
                    if let Some(a) = weak.upgrade() {
                        a.filing_move(id, t);
                    }
                }
            }
        });
        dialog.present(Some(&self.window));
    }

    fn filing_move(self: &Rc<Self>, id: i64, folder: String) {
        match self.engine.filing_move(id, folder) {
            Ok(it) => self.toast(&format!("Verschoben nach {}. Mail42 merkt sich das.", it.folder.replace('/', " › "))),
            Err(e) => self.toast(&plain_error(&e)),
        }
        self.filing_changed();
    }

    /// „Wo sollen Anhänge hin?“ – drei Wege, ohne Fachwörter (Kai 28.12.2026).
    fn ask_where(self: &Rc<Self>) {
        let dialog = adw::AlertDialog::new(Some("Wo sollen Anhänge hin?"), None);
        dialog.add_response("cancel", "Abbrechen");
        let list = gtk::ListBox::new();
        list.add_css_class("boxed-list");
        for (key, title, line) in [
            ("drive", "Google Drive", "Anmelden mit Google"),
            ("folder", "Ordner auf dem Rechner", "Zum Beispiel Dokumente › Mail42"),
            ("cloud", "Nextcloud oder Strato HiDrive", "Nur Adresse, Benutzer und Passwort"),
        ] {
            let r = adw::ActionRow::new();
            r.set_title(title);
            r.set_subtitle(line);
            r.set_activatable(true);
            r.set_widget_name(key);
            r.add_suffix(&gtk::Image::from_icon_name("go-next-symbolic"));
            list.append(&r);
        }
        dialog.set_extra_child(Some(&list));
        let weak = Rc::downgrade(self);
        let d2 = dialog.clone();
        list.connect_row_activated(move |_, r| {
            d2.close();
            let Some(a) = weak.upgrade() else { return };
            match r.widget_name().as_str() {
                "drive" => {
                    let s = a.engine.filing_setup();
                    a.set_filing(Some(true), Some(true), None, None);
                    if !s.drive_connected {
                        a.connect_drive();
                    }
                }
                "folder" => a.pick_filing_folder(true),
                _ => a.dav_dialog(),
            }
        });
        dialog.present(Some(&self.window));
    }

    fn pick_filing_folder(self: &Rc<Self>, enable: bool) {
        let fd = gtk::FileDialog::new();
        fd.set_title("Ordner für Anhänge");
        fd.set_accept_label(Some("Diesen Ordner nehmen"));
        let docs = glib::user_special_dir(glib::UserDirectory::Documents).unwrap_or_else(glib::home_dir);
        fd.set_initial_folder(Some(&gio::File::for_path(docs)));
        let weak = Rc::downgrade(self);
        fd.select_folder(Some(&self.window), None::<&gio::Cancellable>, move |r| {
            let Some(a) = weak.upgrade() else { return };
            if let Ok(dir) = r {
                if let Some(p) = dir.path() {
                    a.set_filing(if enable { Some(true) } else { None }, None, Some(true), Some(p.to_string_lossy().to_string()));
                }
            }
        });
    }

    /// Google Drive verbinden: Anmeldung im Browser, danach legt Mail42 seinen Ordner „Mail42“ an.
    fn connect_drive(self: &Rc<Self>) {
        if self.drive_waiting.get() {
            return;
        }
        let url = match self.engine.filing_drive_begin() {
            Ok(u) => u,
            Err(e) => return self.toast(&plain_error(&e)),
        };
        self.drive_waiting.set(true);
        self.filing_reload();
        gtk::UriLauncher::new(&url).launch(Some(&self.window), None::<&gio::Cancellable>, |_| {});
        let engine = self.engine.clone();
        let a = self.clone();
        bg(move || engine.filing_drive_finish(), move |r| {
            a.drive_waiting.set(false);
            a.window.present();
            match r {
                Ok(s) => {
                    a.toast(&if s.drive_email.is_empty() { "Google Drive verbunden".to_string() } else { format!("Google Drive verbunden ({})", s.drive_email) });
                    if !s.enabled {
                        let _ = a.engine.set_filing(true, true, s.local_on, s.local_path.clone());
                    }
                }
                Err(e) => a.toast(&plain_error(&e)),
            }
            a.filing_changed();
        });
    }

    /// Eigene Cloud verbinden: Adresse, Benutzer, (App-)Passwort.
    fn dav_dialog(self: &Rc<Self>) {
        let dialog = adw::AlertDialog::new(
            Some("Nextcloud · HiDrive"),
            Some("Bei Nextcloud reicht die Adresse, z. B. cloud.firma.de. Bei HiDrive: hidrive.strato.com. Am besten ein App-Passwort nehmen."),
        );
        let list = gtk::ListBox::new();
        list.add_css_class("boxed-list");
        let url = adw::EntryRow::new();
        url.set_title("Adresse");
        let user = adw::EntryRow::new();
        user.set_title("Benutzer");
        let pass = adw::PasswordEntryRow::new();
        pass.set_title("Passwort");
        list.append(&url);
        list.append(&user);
        list.append(&pass);
        let err = label("", &[]);
        err.set_wrap(true);
        let bx = vbox(8);
        bx.append(&list);
        bx.append(&err);
        dialog.set_extra_child(Some(&bx));
        dialog.add_response("cancel", "Abbrechen");
        dialog.add_response("ok", "Verbinden");
        dialog.set_response_appearance("ok", adw::ResponseAppearance::Suggested);
        dialog.set_close_response("cancel");
        // Selbst schließen, damit Fehler im Dialog stehen bleiben.
        dialog.set_response_enabled("ok", true);
        let weak = Rc::downgrade(self);
        let d2 = dialog.clone();
        let busy = Rc::new(Cell::new(false));
        dialog.connect_response(Some("ok"), move |d, _| {
            let Some(a) = weak.upgrade() else { return };
            if busy.get() {
                return;
            }
            let (u, n, p) = (url.text().trim().to_string(), user.text().trim().to_string(), pass.text().to_string());
            if u.is_empty() || n.is_empty() || p.is_empty() {
                err.set_markup(&format!("<span foreground=\"{ACHTUNG}\">Bitte Adresse, Benutzer und Passwort eintragen.</span>"));
                d.present(Some(&a.window));
                return;
            }
            busy.set(true);
            d.set_response_label("ok", "Prüfe …");
            let engine = a.engine.clone();
            let (a2, d3, err2, busy2) = (a.clone(), d2.clone(), err.clone(), busy.clone());
            bg(move || engine.filing_dav_connect(u, n, p), move |r| {
                busy2.set(false);
                d3.set_response_label("ok", "Verbinden");
                match r {
                    Ok(s) => {
                        if !s.enabled {
                            let _ = a2.engine.set_filing(true, s.drive_on, s.local_on, s.local_path.clone());
                        }
                        a2.toast("Cloud verbunden. Anhänge kommen in den Ordner „Mail42“.");
                        a2.filing_changed();
                    }
                    Err(e) => {
                        err2.set_markup(&format!("<span foreground=\"{ACHTUNG}\">{}</span>", glib::markup_escape_text(&plain_error(&e))));
                        d3.present(Some(&a2.window));
                    }
                }
            });
        });
        dialog.present(Some(&self.window));
    }

    /// „Alte Anhänge ablegen“: Zeitraum wählen, durchsehen lassen, Vorschau, ein OK.
    fn old_attachments(self: &Rc<Self>, f: &Rc<FilingUi>) {
        let g = adw::PreferencesGroup::new();
        g.set_title("Alte Anhänge ablegen");
        let card = vbox(8);
        card.add_css_class("card");
        let inner = vbox(8);
        inner.set_margin_start(14);
        inner.set_margin_end(14);
        inner.set_margin_top(12);
        inner.set_margin_bottom(12);
        card.append(&inner);
        g.add(&card);
        f.content.append(&g);

        if f.scanning.get() {
            inner.append(&label(&f.scan_line.borrow(), &["dim-label"]));
            return;
        }
        let plan = f.plan.borrow().clone();
        match plan {
            Some(pl) if pl.files == 0 => {
                inner.append(&label(if pl.duplicates > 0 { "Alles schon abgelegt." } else { "Keine weiteren Anhänge gefunden." }, &["dim-label"]));
                let ok = text_button("OK", &["m42-pill"]);
                ok.set_halign(gtk::Align::Start);
                let weak = Rc::downgrade(self);
                let f2 = f.clone();
                ok.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        *f2.plan.borrow_mut() = None;
                        a.engine.filing_scan_cancel();
                        a.filing_reload();
                    }
                });
                inner.append(&ok);
            }
            Some(pl) => {
                inner.append(&label(&format!("{} Dateien in {} Ordner", pl.files, pl.groups.len()), &["heading"]));
                if pl.duplicates > 0 {
                    inner.append(&label(&format!("{} doppelte bleiben weg", pl.duplicates), &["dim-label", "caption"]));
                }
                for gr in pl.groups.iter().take(12) {
                    let r = hbox(8);
                    r.append(&gtk::Image::from_icon_name("folder-symbolic"));
                    let n = line(&gr.folder.replace('/', " › "), &[]);
                    n.set_hexpand(true);
                    r.append(&n);
                    if gr.new_category {
                        let l = gtk::Label::new(None);
                        l.set_markup(&format!("<span foreground=\"{BLUE}\">neu</span>"));
                        r.append(&l);
                    }
                    r.append(&label(&gr.count.to_string(), &["dim-label"]));
                    inner.append(&r);
                }
                if pl.groups.len() > 12 {
                    inner.append(&label(&format!("und {} weitere", pl.groups.len() - 12), &["dim-label", "caption"]));
                }
                let row = hbox(8);
                let go = text_button("Ablegen", &["suggested-action", "m42-pill"]);
                let weak = Rc::downgrade(self);
                let f2 = f.clone();
                go.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        if let Err(e) = a.engine.filing_scan_apply() {
                            a.toast(&plain_error(&e));
                        } else {
                            a.toast("Wird abgelegt. Das läuft im Hintergrund weiter.");
                        }
                        *f2.plan.borrow_mut() = None;
                        a.filing_changed();
                    }
                });
                row.append(&go);
                let no = text_button("Verwerfen", &["m42-pill"]);
                let weak = Rc::downgrade(self);
                let f2 = f.clone();
                no.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        *f2.plan.borrow_mut() = None;
                        a.engine.filing_scan_cancel();
                        a.filing_reload();
                    }
                });
                row.append(&no);
                inner.append(&row);
            }
            None => {
                let t = label("Mail42 sieht das Postfach durch und zeigt vorher, was wohin kommt.", &["dim-label"]);
                t.set_wrap(true);
                inner.append(&t);
                let ranges = hbox(6);
                ranges.add_css_class("linked");
                let mut first: Option<gtk::ToggleButton> = None;
                for (days, text) in [(30i64, "1 Monat"), (365, "1 Jahr"), (0, "Alles")] {
                    let b = gtk::ToggleButton::with_label(text);
                    if let Some(f0) = &first {
                        b.set_group(Some(f0));
                    } else {
                        first = Some(b.clone());
                    }
                    b.set_active(f.range.get() == days);
                    let f2 = f.clone();
                    b.connect_toggled(move |b| {
                        if b.is_active() {
                            f2.range.set(days);
                        }
                    });
                    ranges.append(&b);
                }
                ranges.set_halign(gtk::Align::Start);
                inner.append(&ranges);
                let go = text_button("Durchsehen", &["m42-pill"]);
                go.set_halign(gtk::Align::Start);
                let weak = Rc::downgrade(self);
                let f2 = f.clone();
                go.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        a.filing_scan(f2.clone());
                    }
                });
                inner.append(&go);
            }
        }
    }

    fn filing_scan(self: &Rc<Self>, f: Rc<FilingUi>) {
        f.scanning.set(true);
        *f.plan.borrow_mut() = None;
        *f.scan_line.borrow_mut() = "Sieht nach …".into();
        self.filing_reload();
        let now = glib::real_time() / 1_000_000;
        let from = if f.range.get() == 0 { 0 } else { now - f.range.get() * 86_400 };
        let engine = self.engine.clone();
        let (tx, rx) = async_channel::unbounded::<String>();
        let a = self.clone();
        glib::spawn_future_local({
            let f = f.clone();
            let a = a.clone();
            async move {
                while let Ok(line) = rx.recv().await {
                    *f.scan_line.borrow_mut() = line;
                    a.filing_reload();
                }
            }
        });
        bg(
            move || -> Result<FilingPlan, String> {
                let mut s = engine.filing_scan_start(from, now + 60);
                while !s.finished {
                    s = engine.filing_scan_step(10).map_err(|e| plain_error(&e))?;
                    let _ = tx.send_blocking(if s.total == 0 { "Sieht nach …".into() } else { format!("Sieht nach … {} von {} Mails", s.done, s.total) });
                }
                Ok(engine.filing_scan_plan())
            },
            move |r| {
                f.scanning.set(false);
                match r {
                    Ok(p) => *f.plan.borrow_mut() = Some(p),
                    Err(e) => a.toast(&e),
                }
                a.filing_reload();
            },
        );
    }
}

fn host_of(url: &str) -> String {
    let u = url.split("://").nth(1).unwrap_or(url);
    u.split('/').next().unwrap_or(u).to_string()
}

fn pretty_path(p: &str) -> String {
    let home = glib::home_dir();
    let home = home.to_string_lossy();
    let rest = p.strip_prefix(home.as_ref()).unwrap_or(p).trim_start_matches('/');
    rest.replace('/', " › ")
}
