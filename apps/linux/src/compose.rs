//! Schreiben: neue Mail, Antworten, Weiterleiten, Entwürfe. Eigenes Fenster, damit man nebenbei lesen kann.

use crate::app::App;
use crate::util::*;
use adw::prelude::*;
use gtk::{gio, glib};
use mail42_core::{Draft, DraftAttachment};
use std::cell::RefCell;
use std::rc::Rc;

impl App {
    pub fn compose_new(self: &Rc<Self>) {
        match self.engine.new_draft(0) {
            Ok(d) => self.compose(d),
            Err(e) => {
                self.toast(&plain_error(&e));
                self.add_account_dialog();
            }
        }
    }

    pub fn compose_to(self: &Rc<Self>, to: &str) {
        if let Ok(mut d) = self.engine.new_draft(0) {
            d.to = to.to_string();
            self.compose(d);
        }
    }

    pub fn reply(self: &Rc<Self>, id: i64, all: bool) {
        // Gemeinsame Postfächer: warnen, wenn schon jemand anderes antwortet.
        if let Ok(w) = self.engine.reply_warning(id) {
            if !w.is_empty() {
                self.toast(&w);
            }
        }
        match self.engine.reply_draft(id, all) {
            Ok(d) => self.compose(d),
            Err(e) => self.toast(&plain_error(&e)),
        }
    }

    pub fn forward(self: &Rc<Self>, id: i64) {
        match self.engine.forward_draft(id) {
            Ok(d) => self.compose(d),
            Err(e) => self.toast(&plain_error(&e)),
        }
    }

    pub fn compose(self: &Rc<Self>, draft: Draft) {
        let win = adw::Window::new();
        win.set_title(Some(match draft.kind {
            mail42_core::DraftKind::Reply | mail42_core::DraftKind::ReplyAll => "Antworten",
            mail42_core::DraftKind::Forward => "Weiterleiten",
            _ => "Neue Mail",
        }));
        win.set_default_size(780, 720);
        win.set_transient_for(Some(&self.window));
        win.add_css_class("m42-compose");
        let draft = Rc::new(RefCell::new(draft));
        let sent = Rc::new(std::cell::Cell::new(false));

        let tv = adw::ToolbarView::new();
        let header = adw::HeaderBar::new();
        let send = gtk::Button::new();
        let sb = hbox(8);
        sb.append(&gtk::Image::from_icon_name("mail-send-symbolic"));
        sb.append(&label("Senden", &[]));
        send.set_child(Some(&sb));
        send.add_css_class("suggested-action");
        send.add_css_class("m42-pill");
        header.pack_end(&send);
        let later = gtk::MenuButton::new();
        later.set_icon_name("alarm-symbolic");
        later.set_tooltip_text(Some("Später senden"));
        header.pack_end(&later);
        let attach = gtk::Button::from_icon_name("mail-attachment-symbolic");
        attach.set_tooltip_text(Some("Datei anhängen"));
        header.pack_start(&attach);
        let check = gtk::Button::with_label("ABC ✓");
        check.set_tooltip_text(Some("Rechtschreibung prüfen"));
        check.add_css_class("flat");
        header.pack_start(&check);
        let snippets = gtk::MenuButton::new();
        snippets.set_icon_name("insert-text-symbolic");
        snippets.set_tooltip_text(Some("Textbausteine"));
        header.pack_start(&snippets);
        tv.add_top_bar(&header);

        let body = vbox(0);
        body.add_css_class("m42-compose");
        // Von (bei mehreren Konten)
        let accounts = self.engine.accounts().unwrap_or_default();
        let from = gtk::DropDown::from_strings(
            &accounts.iter().map(|a| format!("{} <{}>", a.label, a.email)).collect::<Vec<_>>().iter().map(String::as_str).collect::<Vec<_>>(),
        );
        if let Some(pos) = accounts.iter().position(|a| a.id == draft.borrow().account_id) {
            from.set_selected(pos as u32);
        }
        from.add_css_class("flat");
        if accounts.len() > 1 {
            body.append(&field_row("Von", &from));
        }
        let to = entry(&draft.borrow().to, "Empfänger");
        body.append(&field_row("An", &to));
        self.suggest_addresses(&to);
        let cc = entry(&draft.borrow().cc, "");
        let bcc = entry(&draft.borrow().bcc, "");
        let cc_row = field_row("Kopie", &cc);
        let bcc_row = field_row("Blind", &bcc);
        let show_cc = !draft.borrow().cc.is_empty() || !draft.borrow().bcc.is_empty();
        cc_row.set_visible(show_cc);
        bcc_row.set_visible(show_cc);
        self.suggest_addresses(&cc);
        self.suggest_addresses(&bcc);
        if !show_cc {
            let more = text_button("Kopie, Blindkopie", &["flat", "m42-link"]);
            more.set_halign(gtk::Align::End);
            more.set_margin_end(14);
            let (c, b) = (cc_row.clone(), bcc_row.clone());
            more.connect_clicked(move |m| {
                c.set_visible(true);
                b.set_visible(true);
                m.set_visible(false);
            });
            if let Some(last) = to.parent().and_downcast::<gtk::Box>() {
                last.append(&more);
            }
        }
        body.append(&cc_row);
        body.append(&bcc_row);
        let subject = entry(&draft.borrow().subject, "Betreff");
        body.append(&field_row("Betreff", &subject));

        let attachments = gtk::FlowBox::new();
        attachments.set_selection_mode(gtk::SelectionMode::None);
        attachments.set_margin_start(14);
        attachments.set_margin_end(14);
        attachments.set_max_children_per_line(4);
        body.append(&attachments);

        let text = gtk::TextView::new();
        text.set_wrap_mode(gtk::WrapMode::WordChar);
        text.add_css_class("m42-compose-body");
        text.set_left_margin(22);
        text.set_right_margin(22);
        text.set_top_margin(16);
        text.set_bottom_margin(16);
        text.buffer().set_text(&draft.borrow().body);
        text.set_vexpand(true);
        let sc = gtk::ScrolledWindow::new();
        sc.set_vexpand(true);
        sc.set_child(Some(&text));
        body.append(&sc);
        if !draft.borrow().history_text.is_empty() {
            let exp = gtk::Expander::new(Some(&if draft.borrow().history_label.is_empty() { "Verlauf".to_string() } else { draft.borrow().history_label.clone() }));
            exp.set_margin_start(22);
            exp.set_margin_end(22);
            exp.set_margin_bottom(10);
            let h = label(&draft.borrow().history_text, &["m42-history"]);
            h.set_wrap(true);
            h.set_selectable(true);
            let hs = gtk::ScrolledWindow::new();
            hs.set_max_content_height(260);
            hs.set_propagate_natural_height(true);
            hs.set_child(Some(&h));
            exp.set_child(Some(&hs));
            body.append(&exp);
        }
        let (fmt, fmt_bar) = crate::format::Format::install(&text);
        tv.add_bottom_bar(&fmt_bar);
        tv.set_content(Some(&body));
        win.set_content(Some(&tv));

        let render_attachments = {
            let draft = draft.clone();
            let attachments = attachments.clone();
            Rc::new(move || {
                attachments.remove_all();
                let list = draft.borrow().attachments.clone();
                for (i, att) in list.iter().enumerate() {
                    let b = hbox(6);
                    b.add_css_class("m42-attachment");
                    b.append(&gtk::Image::from_icon_name("mail-attachment-symbolic"));
                    b.append(&label(&format!("{} · {}", att.name, att.size_label), &[]));
                    let x = gtk::Button::from_icon_name("window-close-symbolic");
                    x.add_css_class("flat");
                    let d = draft.clone();
                    let fb = attachments.clone();
                    let child_index = i;
                    x.connect_clicked(move |_| {
                        d.borrow_mut().attachments.remove(child_index);
                        if let Some(c) = fb.child_at_index(child_index as i32) {
                            fb.remove(&c);
                        }
                    });
                    b.append(&x);
                    attachments.insert(&b, -1);
                }
            })
        };
        render_attachments();

        // Felder in den Entwurf übernehmen.
        let collect = {
            let draft = draft.clone();
            let (to, cc, bcc, subject, text, from) = (to.clone(), cc.clone(), bcc.clone(), subject.clone(), text.clone(), from.clone());
            let fmt = fmt.clone();
            let accounts = accounts.clone();
            Rc::new(move || -> Draft {
                let mut d = draft.borrow_mut();
                d.to = to.text().to_string();
                d.cc = cc.text().to_string();
                d.bcc = bcc.text().to_string();
                d.subject = subject.text().to_string();
                let buf = text.buffer();
                d.body = buf.text(&buf.start_iter(), &buf.end_iter(), false).to_string();
                d.body_html = fmt.html();
                if let Some(a) = accounts.get(from.selected() as usize) {
                    d.account_id = a.id;
                }
                d.clone()
            })
        };

        // Senden mit „Rückgängig“ (Mail wartet kurz im Postausgang).
        let weak = Rc::downgrade(self);
        let (c, w, s) = (collect.clone(), win.clone(), sent.clone());
        send.connect_clicked(move |_| {
            let Some(a) = weak.upgrade() else { return };
            let d = c();
            if d.to.trim().is_empty() && d.cc.trim().is_empty() && d.bcc.trim().is_empty() {
                a.toast("Bitte mindestens einen Empfänger eintragen.");
                return;
            }
            match a.engine.send_with_undo(d) {
                Ok(entry) => {
                    s.set(true);
                    w.close();
                    let secs = a.engine.undo_send_seconds();
                    let a2 = a.clone();
                    let id = entry.id;
                    a.toast_undo("Wird gesendet …", secs.max(3), move || {
                        if let Ok(d) = a2.engine.cancel_outbox(id) {
                            a2.compose(d);
                        }
                    });
                    let a3 = a.clone();
                    glib::timeout_add_local_once(std::time::Duration::from_secs(secs as u64 + 1), move || {
                        let engine = a3.engine.clone();
                        let a4 = a3.clone();
                        bg(move || engine.send_due(), move |r| {
                            if !r.failed.is_empty() {
                                a4.toast(&r.failed.join("\n"));
                            } else if let Some(s) = r.sent.first() {
                                a4.toast(s);
                            }
                            a4.after_change();
                        });
                    });
                }
                Err(e) => a.toast(&plain_error(&e)),
            }
        });

        // Später senden
        let pop = gtk::Popover::new();
        let pb = vbox(0);
        pb.set_margin_top(6);
        pb.set_margin_bottom(6);
        for opt in self.engine.send_later_options() {
            let b = text_button(&opt.label, &["flat"]);
            b.child().and_downcast::<gtk::Label>().map(|l| l.set_xalign(0.0));
            let weak = Rc::downgrade(self);
            let (c, w, s, p) = (collect.clone(), win.clone(), sent.clone(), pop.clone());
            let at = opt.at;
            b.connect_clicked(move |_| {
                p.popdown();
                let Some(a) = weak.upgrade() else { return };
                match a.engine.send_later(c(), at) {
                    Ok(e) => {
                        s.set(true);
                        w.close();
                        a.toast(&format!("Geht raus: {}", e.due_label));
                        a.refresh_sidebar();
                    }
                    Err(e) => a.toast(&plain_error(&e)),
                }
            });
            pb.append(&b);
        }
        pop.set_child(Some(&pb));
        later.set_popover(Some(&pop));

        // Anhängen
        let weak = Rc::downgrade(self);
        let (d, w, ra) = (draft.clone(), win.clone(), render_attachments.clone());
        attach.connect_clicked(move |_| {
            let Some(_a) = weak.upgrade() else { return };
            let dialog = gtk::FileDialog::new();
            dialog.set_title("Dateien anhängen");
            let (d, ra) = (d.clone(), ra.clone());
            dialog.open_multiple(Some(&w), None::<&gio::Cancellable>, move |r| {
                let Ok(files) = r else { return };
                for i in 0..files.n_items() {
                    let Some(f) = files.item(i).and_downcast::<gio::File>() else { continue };
                    let Some(path) = f.path() else { continue };
                    let size = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
                    d.borrow_mut().attachments.push(DraftAttachment {
                        name: path.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default(),
                        path: path.to_string_lossy().to_string(),
                        original_index: -1,
                        size_label: bytes_label(size),
                    });
                }
                ra();
            });
        });
        // Dateien ins Fenster ziehen hängt sie an.
        let drop = gtk::DropTarget::new(gio::File::static_type(), gtk::gdk::DragAction::COPY);
        drop.set_types(&[gtk::gdk::FileList::static_type()]);
        let (d, ra) = (draft.clone(), render_attachments.clone());
        drop.connect_drop(move |_, value, _, _| {
            if let Ok(list) = value.get::<gtk::gdk::FileList>() {
                for f in list.files() {
                    if let Some(path) = f.path() {
                        let size = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
                        d.borrow_mut().attachments.push(DraftAttachment {
                            name: path.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default(),
                            path: path.to_string_lossy().to_string(),
                            original_index: -1,
                            size_label: bytes_label(size),
                        });
                    }
                }
                ra();
                return true;
            }
            false
        });
        body.add_controller(drop);

        // Rechtschreibung (ABC ✓)
        let weak = Rc::downgrade(self);
        let t2 = text.clone();
        check.connect_clicked(move |_| {
            let Some(a) = weak.upgrade() else { return };
            let buf = t2.buffer();
            let content = buf.text(&buf.start_iter(), &buf.end_iter(), false).to_string();
            let engine = a.engine.clone();
            let a2 = a.clone();
            let t3 = t2.clone();
            a.toast("Text wird geprüft …");
            bg(move || engine.check_text(content), move |r| match r {
                Ok(check) if check.fixes.is_empty() => a2.toast(if check.note.is_empty() { "Keine Fehler gefunden." } else { &check.note }),
                Ok(check) => a2.show_fixes(&t3, check.fixes.iter().map(|f| (f.from.clone(), f.to.clone(), f.why.clone())).collect()),
                Err(e) => a2.toast(&plain_error(&e)),
            });
        });

        // Textbausteine
        let sp = gtk::Popover::new();
        let sbx = vbox(0);
        sbx.set_margin_top(6);
        sbx.set_margin_bottom(6);
        let list = self.engine.snippets();
        if list.is_empty() {
            sbx.append(&label("Noch keine Textbausteine (Einstellungen).", &["dim-label"]));
        }
        for sn in list {
            let b = text_button(&sn.title, &["flat"]);
            b.child().and_downcast::<gtk::Label>().map(|l| l.set_xalign(0.0));
            let weak = Rc::downgrade(self);
            let (t2, to2, p) = (text.clone(), to.clone(), sp.clone());
            let id = sn.id.clone();
            b.connect_clicked(move |_| {
                p.popdown();
                if let Some(a) = weak.upgrade() {
                    if let Ok(txt) = a.engine.snippet_text(id.clone(), to2.text().to_string()) {
                        t2.buffer().insert_at_cursor(&txt);
                    }
                }
            });
            sbx.append(&b);
        }
        sp.set_child(Some(&sbx));
        snippets.set_popover(Some(&sp));

        // Schließen: Entwurf speichern?
        let weak = Rc::downgrade(self);
        let (c, s) = (collect.clone(), sent.clone());
        let original = draft.borrow().clone();
        win.connect_close_request(move |w| {
            if s.get() {
                return glib::Propagation::Proceed;
            }
            let Some(a) = weak.upgrade() else { return glib::Propagation::Proceed };
            let d = c();
            let changed = d.to != original.to || d.subject != original.subject || d.body != original.body || d.attachments.len() != original.attachments.len();
            if !changed {
                return glib::Propagation::Proceed;
            }
            let dialog = adw::AlertDialog::new(Some("Entwurf speichern?"), Some("Die Mail ist noch nicht gesendet."));
            dialog.add_response("discard", "Verwerfen");
            dialog.add_response("cancel", "Weiterschreiben");
            dialog.add_response("save", "Speichern");
            dialog.set_response_appearance("discard", adw::ResponseAppearance::Destructive);
            dialog.set_response_appearance("save", adw::ResponseAppearance::Suggested);
            dialog.set_default_response(Some("save"));
            dialog.set_close_response("cancel");
            let (w2, s2) = (w.clone(), s.clone());
            let a2 = a.clone();
            dialog.connect_response(None, move |_, resp| match resp {
                "save" => {
                    let engine = a2.engine.clone();
                    let d = d.clone();
                    let a3 = a2.clone();
                    bg(move || engine.save_draft(d), move |r| {
                        a3.toast(&match r { Ok(_) => "Entwurf gespeichert.".into(), Err(e) => plain_error(&e) });
                        a3.refresh_sidebar();
                    });
                    s2.set(true);
                    w2.close();
                }
                "discard" => {
                    s2.set(true);
                    w2.close();
                }
                _ => {}
            });
            dialog.present(Some(w));
            glib::Propagation::Stop
        });

        win.present();
        if draft.borrow().to.is_empty() {
            to.grab_focus();
        } else {
            text.grab_focus();
            let buf = text.buffer();
            buf.place_cursor(&buf.start_iter());
        }
    }

    fn show_fixes(self: &Rc<Self>, text: &gtk::TextView, fixes: Vec<(String, String, String)>) {
        let mut body = String::new();
        for (from, to, why) in &fixes {
            body.push_str(&format!("„{from}“ → „{to}“{}\n", if why.is_empty() { String::new() } else { format!(" ({why})") }));
        }
        let dialog = adw::AlertDialog::new(Some(&format!("{} Vorschläge", fixes.len())), Some(&body));
        dialog.add_response("cancel", "Lassen");
        dialog.add_response("fix", "Alle übernehmen");
        dialog.set_response_appearance("fix", adw::ResponseAppearance::Suggested);
        let t = text.clone();
        dialog.connect_response(Some("fix"), move |_, _| {
            let buf = t.buffer();
            let mut content = buf.text(&buf.start_iter(), &buf.end_iter(), false).to_string();
            for (from, to, _) in &fixes {
                content = content.replacen(from, to, 1);
            }
            buf.set_text(&content);
        });
        dialog.present(Some(&self.window));
    }

    /// Vorschläge für Adressen beim Tippen (bis zu 20, wie auf den anderen Geräten).
    fn suggest_addresses(self: &Rc<Self>, entry: &gtk::Entry) {
        let pop = gtk::Popover::new();
        pop.set_parent(entry);
        pop.set_autohide(false);
        pop.set_has_arrow(false);
        pop.set_position(gtk::PositionType::Bottom);
        let list = gtk::ListBox::new();
        list.set_selection_mode(gtk::SelectionMode::None);
        let sc = gtk::ScrolledWindow::new();
        sc.set_max_content_height(260);
        sc.set_propagate_natural_height(true);
        sc.set_min_content_width(380);
        sc.set_child(Some(&list));
        pop.set_child(Some(&sc));
        let engine = self.engine.clone();
        let (p, l) = (pop.clone(), list.clone());
        entry.connect_changed(move |e| {
            let text = e.text().to_string();
            let current = text.rsplit(',').next().unwrap_or("").trim().to_string();
            l.remove_all();
            if current.len() < 2 || !e.has_focus() {
                p.popdown();
                return;
            }
            let found = engine.suggest_contacts(current.clone());
            if found.is_empty() {
                p.popdown();
                return;
            }
            for s in found.into_iter().take(20) {
                let b = text_button(&s, &["flat"]);
                b.child().and_downcast::<gtk::Label>().map(|x| x.set_xalign(0.0));
                let (e2, p2) = (e.clone(), p.clone());
                b.connect_clicked(move |_| {
                    let t = e2.text().to_string();
                    let head = match t.rfind(',') {
                        Some(i) => format!("{}, ", t[..i].trim()),
                        None => String::new(),
                    };
                    e2.set_text(&format!("{head}{s}, "));
                    e2.set_position(-1);
                    p2.popdown();
                });
                l.append(&b);
            }
            p.popup();
        });
        let p = pop.clone();
        let focus = gtk::EventControllerFocus::new();
        focus.connect_leave(move |_| {
            let p = p.clone();
            glib::timeout_add_local_once(std::time::Duration::from_millis(200), move || p.popdown());
        });
        entry.add_controller(focus);
    }
}

fn entry(text: &str, placeholder: &str) -> gtk::Entry {
    let e = gtk::Entry::new();
    e.set_text(text);
    e.set_placeholder_text(Some(placeholder));
    e.add_css_class("m42-field");
    e.set_hexpand(true);
    e
}

fn field_row(title: &str, w: &impl IsA<gtk::Widget>) -> gtk::Box {
    let outer = vbox(0);
    let row = hbox(8);
    row.set_margin_start(22);
    row.set_margin_end(14);
    row.set_margin_top(4);
    row.set_margin_bottom(4);
    let l = label(title, &["m42-field-label"]);
    row.append(&l);
    row.append(w);
    outer.append(&row);
    let sep = gtk::Box::new(gtk::Orientation::Horizontal, 0);
    sep.add_css_class("m42-separator");
    sep.set_margin_start(22);
    sep.set_margin_end(22);
    outer.append(&sep);
    outer
}
