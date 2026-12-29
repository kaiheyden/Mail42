//! Lesebereich: Kopf der Mail, Hinweise (Termin, Kontakt, Einladung), Anhänge, Inhalt, Antworten.

use crate::app::App;
use crate::util::*;
use adw::prelude::*;
use gtk::{gio, glib};
use mail42_core::{InviteAnswer, MessageDetail, UnsubscribeWay};
use std::rc::Rc;
use webkit::prelude::*;

/// Misst die Mail und verkleinert sie per CSS-Zoom auf die Breite des Fensters (nie vergrößern).
const FIT_JS: &str = r#"
(function(){
  var w = document.querySelector('.m42-wrap'); if (!w) return;
  w.style.zoom = 1;
  var avail = document.documentElement.clientWidth;
  var need = Math.max(w.scrollWidth, document.documentElement.scrollWidth);
  if (need > avail + 2) w.style.zoom = Math.max(0.35, avail / need);
})();
"#;

/// Zitierten Verlauf und lange Signaturen hinter „···“ einklappen (wie Android).
const FOLD_JS: &str = r#"
(function(){
  if (window.__m42f) return; window.__m42f = 1;
  var w = document.querySelector('.m42-wrap'); if (!w || w.querySelector('details.m42-more')) return;
  function before(el){ var r = document.createRange(); r.setStart(w, 0); r.setEndBefore(el); return r.toString().replace(/\s+/g,'').length; }
  function fold(el){
    var d = document.createElement('details'); d.className = 'm42-more';
    var s = document.createElement('summary'); s.textContent = '···'; d.appendChild(s);
    el.parentNode.insertBefore(d, el);
    var n = el; while (n) { var next = n.nextSibling; d.appendChild(n); n = next; }
  }
  var q = w.querySelector('.gmail_quote, blockquote[type="cite"], #divRplyFwdMsg, #appendonsend, .moz-cite-prefix, #mail-editor-reference-message-container, .yahoo_quoted, div[name="quote"], div[style*="border-top:solid #E1E1E1"], div[style*="border-top: solid #E1E1E1"], div[style*="border-top:solid #B5C4DF"], div[style*="border-top: solid #B5C4DF"]');
  if (q) {
    if (q.previousElementSibling && q.previousElementSibling.tagName == 'HR') q = q.previousElementSibling;
    if (before(q) > 0) fold(q);
  }
  var sig = w.querySelector('.gmail_signature, .moz-signature, [data-smartmail="gmail_signature"]');
  if (sig && !sig.closest('details') && sig.offsetHeight > 140 && before(sig) > 0) fold(sig);
})();
"#;

impl App {
    pub fn show_reader_empty(self: &Rc<Self>) {
        let ui = self.mail.borrow();
        let Some(ui) = ui.as_ref() else { return };
        clear(&ui.reader);
        let bx = vbox(14);
        bx.set_valign(gtk::Align::Center);
        bx.set_halign(gtk::Align::Center);
        bx.set_vexpand(true);
        let mark = brand_mark("mail42", "", "", 64);
        mark.set_halign(gtk::Align::Center);
        mark.set_opacity(0.8);
        bx.append(&mark);
        bx.append(&label("Keine Mail ausgewählt", &["m42-empty"]));
        ui.reader.append(&bx);
    }

    /// Mail im Lesebereich zeigen und als gelesen markieren.
    pub fn open_message(self: &Rc<Self>, id: i64) {
        self.open_id.set(id);
        let engine = self.engine.clone();
        let dark = self.dark.get();
        let a = self.clone();
        bg(
            move || {
                let detail = engine.message(id, dark);
                if detail.as_ref().map(|d| d.unread).unwrap_or(false) {
                    let _ = engine.set_read(id, true);
                    let _ = engine.push_changes();
                }
                detail
            },
            move |detail| {
                if a.open_id.get() != id {
                    return;
                }
                match detail {
                    Ok(d) => {
                        let was_unread = d.unread;
                        a.render_message(d);
                        if was_unread {
                            if let Some(r) = a.rows.borrow_mut().iter_mut().find(|r| r.id == id) {
                                r.unread = false;
                            }
                            a.refresh_row(id);
                            a.refresh_sidebar();
                        }
                    }
                    Err(e) => {
                        a.show_reader_empty();
                        a.toast(&plain_error(&e));
                    }
                }
            },
        );
    }

    fn render_message(self: &Rc<Self>, d: MessageDetail) {
        let ui = self.mail.borrow();
        let Some(ui) = ui.as_ref() else { return };
        clear(&ui.reader);
        let id = d.id;

        // ---------- Werkzeugleiste oben
        let bar = hbox(4);
        bar.set_margin_start(12);
        bar.set_margin_end(12);
        bar.set_margin_top(8);
        let spacer = gtk::Box::new(gtk::Orientation::Horizontal, 0);
        spacer.set_hexpand(true);
        bar.append(&spacer);
        let unread = icon_button("mail-unread-symbolic", "Als ungelesen markieren");
        let weak = Rc::downgrade(self);
        unread.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.set_read(vec![id], false);
                a.open_id.set(0);
                a.show_reader_empty();
            }
        });
        bar.append(&unread);
        let flag = text_button("⚑", &["flat", "m42-icon"]);
        flag.set_tooltip_text(Some(if d.flagged { "Markierung entfernen" } else { "Markieren" }));
        if !d.flagged {
            flag.set_opacity(0.55);
        }
        if d.flagged {
            flag.add_css_class("m42-flag");
        }
        let weak = Rc::downgrade(self);
        let flagged = d.flagged;
        flag.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.set_flag(vec![id], !flagged);
                a.open_message(id);
            }
        });
        bar.append(&flag);
        let pinned = self.rows.borrow().iter().find(|r| r.id == id).map(|r| r.pinned).unwrap_or(false);
        let pin = icon_button("view-pin-symbolic", if pinned { "Lösen" } else { "Anheften" });
        if pinned {
            pin.add_css_class("m42-flag");
        }
        let weak = Rc::downgrade(self);
        pin.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.set_pin(vec![id], !pinned);
                a.open_message(id);
            }
        });
        bar.append(&pin);
        let more = gtk::MenuButton::new();
        more.set_icon_name("view-more-symbolic");
        more.add_css_class("flat");
        more.set_tooltip_text(Some("Mehr"));
        more.set_popover(Some(&self.reader_menu(&d)));
        bar.append(&more);
        ui.reader.append(&bar);

        // ---------- Kopf
        let head = vbox(6);
        head.set_margin_start(28);
        head.set_margin_end(24);
        let subject = label(if d.subject.is_empty() { "(ohne Betreff)" } else { &d.subject }, &["m42-reader-subject"]);
        subject.set_wrap(true);
        subject.set_selectable(true);
        head.append(&subject);
        let from_row = hbox(8);
        let addresses = self.engine.ui_state("header_addresses".into()) == "1";
        let who = if addresses && !d.sender_email.is_empty() { format!("{} <{}>", d.sender, d.sender_email) } else { d.sender.clone() };
        let from_btn = gtk::Button::new();
        from_btn.add_css_class("flat");
        let fl = label(&who, &["m42-reader-from"]);
        fl.set_ellipsize(gtk::pango::EllipsizeMode::End);
        from_btn.set_child(Some(&fl));
        from_btn.set_tooltip_text(Some(&d.sender_email));
        let to_text = if addresses {
            format!("an {}", d.to.join(", "))
        } else if d.to.len() <= 1 {
            "an dich".to_string()
        } else {
            format!("an dich und {} weitere", d.to.len() - 1)
        };
        from_row.append(&from_btn);
        let to = line(&format!("· {to_text}"), &["m42-reader-meta"]);
        from_row.append(&to);
        let date = label(&d.date_long, &["m42-reader-meta"]);
        from_row.append(&date);
        let weak = Rc::downgrade(self);
        from_btn.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                let now = a.engine.ui_state("header_addresses".into()) == "1";
                let _ = a.engine.set_ui_state("header_addresses".into(), if now { "0" } else { "1" }.into());
                a.open_message(id);
            }
        });
        head.append(&from_row);
        if addresses && !d.cc.is_empty() {
            head.append(&label(&format!("Kopie: {}", d.cc.join(", ")), &["m42-reader-meta"]));
        }
        let cats: Vec<_> = self.rows.borrow().iter().find(|r| r.id == id).map(|r| r.categories.clone()).unwrap_or_default();
        if !cats.is_empty() {
            let chips = hbox(6);
            for c in cats {
                chips.append(&chip(&c.name, &c.color));
            }
            head.append(&chips);
        }
        for w in &d.warnings {
            let l = label(w, &["m42-warning"]);
            l.set_wrap(true);
            head.append(&l);
        }
        if d.protection.encrypted || d.protection.signed {
            let l = label(&d.protection.note, &["m42-reader-meta"]);
            l.set_wrap(true);
            head.append(&l);
        }

        // Einladung
        if let Some(inv) = &d.invitation {
            let card = vbox(4);
            card.add_css_class("m42-hint");
            card.append(&label(&inv.title, &["m42-hint-title"]));
            card.append(&label(&inv.when_label, &[]));
            if !inv.location.is_empty() {
                card.append(&label(&inv.location, &["m42-reader-meta"]));
            }
            if !inv.status_text.is_empty() {
                card.append(&label(&inv.status_text, &["m42-reader-meta"]));
            }
            for c in &inv.conflicts {
                card.append(&label(&format!("Überschneidung: {c}"), &["m42-danger"]));
            }
            if inv.can_answer {
                let row = hbox(8);
                row.set_margin_top(6);
                for (t, ans) in [("Zusagen", InviteAnswer::Accept), ("Vielleicht", InviteAnswer::Tentative), ("Absagen", InviteAnswer::Decline)] {
                    let b = text_button(t, &["m42-pill"]);
                    if t == "Zusagen" {
                        b.add_css_class("suggested-action");
                    }
                    let weak = Rc::downgrade(self);
                    b.connect_clicked(move |_| {
                        if let Some(a) = weak.upgrade() {
                            let engine = a.engine.clone();
                            let a2 = a.clone();
                            bg(move || engine.answer_invitation(id, ans), move |r| {
                                a2.toast(&match r { Ok(o) => o.message, Err(e) => plain_error(&e) });
                                a2.open_message(id);
                                a2.refresh_sidebar();
                            });
                        }
                    });
                    row.append(&b);
                }
                card.append(&row);
            }
            head.append(&card);
        }

        // Terminfrage (Kai: die KI fragt direkt, ob der Termin in den Kalender soll).
        if let Some(h) = &d.event_hint {
            let card = hbox(12);
            card.add_css_class("m42-hint");
            card.add_css_class("attention");
            let col = vbox(2);
            col.set_hexpand(true);
            col.append(&label(&h.headline, &["m42-hint-title"]));
            if !h.when_label.is_empty() {
                col.append(&label(&h.when_label, &[]));
            }
            if !h.conflict.is_empty() {
                col.append(&label(&h.conflict, &["m42-danger"]));
            }
            card.append(&col);
            if !h.entered {
                let yes = text_button(if h.undated { "Termin anlegen" } else { "Ja, eintragen" }, &["m42-brand-pill"]);
                yes.set_valign(gtk::Align::Center);
                let weak = Rc::downgrade(self);
                let undated = h.undated;
                let draft = h.draft.clone();
                yes.connect_clicked(move |_| {
                    let Some(a) = weak.upgrade() else { return };
                    if undated {
                        a.event_dialog(draft.clone(), Some(id));
                        return;
                    }
                    let cals = a.engine.event_target_calendars().unwrap_or_default();
                    if cals.len() > 1 {
                        a.pick_calendar_for_hint(id, cals);
                        return;
                    }
                    let engine = a.engine.clone();
                    let a2 = a.clone();
                    bg(move || engine.enter_event_hint(id), move |r| {
                        a2.toast(&match r { Ok(_) => "Im Kalender eingetragen.".into(), Err(e) => plain_error(&e) });
                        a2.open_message(id);
                        a2.refresh_sidebar();
                    });
                });
                let adjust = text_button("Anpassen", &["flat", "m42-pill"]);
                adjust.set_valign(gtk::Align::Center);
                let weak = Rc::downgrade(self);
                let draft = h.draft.clone();
                adjust.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        a.event_dialog(draft.clone(), Some(id));
                    }
                });
                let no = text_button("Nein", &["flat", "m42-pill"]);
                no.set_valign(gtk::Align::Center);
                let weak = Rc::downgrade(self);
                no.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        let _ = a.engine.dismiss_event_hint(id);
                        a.open_message(id);
                    }
                });
                card.append(&yes);
                card.append(&adjust);
                card.append(&no);
            }
            head.append(&card);
        }

        // Kontaktfrage
        if let Some(c) = &d.contact_hint {
            if c.saved_id == 0 {
                let card = hbox(12);
                card.add_css_class("m42-hint");
                let col = vbox(2);
                col.set_hexpand(true);
                col.append(&label("Als Kontakt speichern?", &["m42-hint-title"]));
                let s = label(&c.summary, &["m42-reader-meta"]);
                s.set_wrap(true);
                col.append(&s);
                card.append(&col);
                let yes = text_button("Speichern", &["m42-brand-pill"]);
                yes.set_valign(gtk::Align::Center);
                let weak = Rc::downgrade(self);
                let contact = c.contact.clone();
                yes.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        let r = a.engine.save_contact_hint(id, contact.clone());
                        a.toast(&match r { Ok(_) => "Kontakt gespeichert.".into(), Err(e) => plain_error(&e) });
                        a.open_message(id);
                    }
                });
                let no = text_button("Nein", &["flat", "m42-pill"]);
                no.set_valign(gtk::Align::Center);
                let weak = Rc::downgrade(self);
                no.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        let _ = a.engine.dismiss_contact_hint(id);
                        a.open_message(id);
                    }
                });
                card.append(&yes);
                card.append(&no);
                head.append(&card);
            }
        }

        // Bilder aus dem Internet gesperrt
        if d.remote_content_blocked && !d.remote_content_loaded {
            let row = hbox(10);
            row.add_css_class("m42-hint");
            let l = line("Bilder aus dem Internet sind zum Schutz gesperrt.", &["m42-reader-meta"]);
            row.append(&l);
            let load = text_button("Laden", &["flat", "m42-link"]);
            let weak = Rc::downgrade(self);
            load.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    let engine = a.engine.clone();
                    let dark = a.dark.get();
                    let a2 = a.clone();
                    bg(move || engine.message_with_images(id, dark), move |r| {
                        if let Ok(d) = r {
                            a2.render_message(d);
                        }
                    });
                }
            });
            let always = text_button("Immer von diesem Absender", &["flat", "m42-link"]);
            let weak = Rc::downgrade(self);
            let sender = d.sender_email.clone();
            always.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    let _ = a.engine.trust_images(sender.clone(), true);
                    a.open_message(id);
                }
            });
            row.append(&load);
            row.append(&always);
            head.append(&row);
        }

        // Anhänge oben (Kai: Anhänge oben, nicht unten).
        if !d.attachments.is_empty() {
            let flow = gtk::FlowBox::new();
            flow.set_selection_mode(gtk::SelectionMode::None);
            flow.set_max_children_per_line(6);
            flow.set_column_spacing(6);
            flow.set_row_spacing(6);
            let filed = self.engine.filing_for_message(id);
            for (i, att) in d.attachments.iter().enumerate() {
                let b = gtk::Button::new();
                b.add_css_class("m42-attachment");
                let r = hbox(8);
                r.append(&gtk::Image::from_icon_name(icon_for(&att.mime_type, &att.name)));
                let col = vbox(0);
                let n = line(&att.name, &[]);
                n.set_max_width_chars(26);
                col.append(&n);
                col.append(&label(&att.size_label, &["m42-reader-meta"]));
                r.append(&col);
                b.set_child(Some(&r));
                b.set_tooltip_text(Some("Öffnen (Rechtsklick: Speichern unter …)"));
                let weak = Rc::downgrade(self);
                let idx = i as u32;
                b.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        a.open_attachment(id, idx);
                    }
                });
                let rc = gtk::GestureClick::new();
                rc.set_button(3);
                let weak = Rc::downgrade(self);
                rc.connect_pressed(move |_, _, _, _| {
                    if let Some(a) = weak.upgrade() {
                        a.save_attachment(id, idx);
                    }
                });
                b.add_controller(rc);
                let cell = hbox(2);
                cell.append(&b);
                if let Some(item) = filed.iter().find(|f| f.index == i as u32) {
                    cell.append(&self.filed_badge(item.clone()));
                }
                flow.insert(&cell, -1);
            }
            head.append(&flow);
            if d.attachments.len() > 1 {
                let all = text_button("Alle speichern …", &["flat", "m42-link"]);
                all.set_halign(gtk::Align::Start);
                let weak = Rc::downgrade(self);
                let count = d.attachments.len() as u32;
                all.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        a.save_all_attachments(id, count);
                    }
                });
                head.append(&all);
            }
        }
        ui.reader.append(&head);

        // ---------- Inhalt
        let web = webkit::WebView::new();
        web.set_vexpand(true);
        web.set_hexpand(true);
        web.set_margin_top(6);
        web.set_margin_start(14);
        web.set_margin_end(8);
        if let Some(s) = webkit::prelude::WebViewExt::settings(&web) {
            s.set_enable_javascript(true);
            s.set_enable_javascript_markup(false);
            s.set_allow_file_access_from_file_urls(false);
            s.set_enable_developer_extras(false);
            s.set_enable_back_forward_navigation_gestures(false);
        }
        web.set_background_color(&gtk::gdk::RGBA::new(0.0, 0.0, 0.0, 0.0));
        // Links öffnen im Browser, nie im Lesebereich.
        web.connect_decide_policy(|_, decision, kind| {
            if kind == webkit::PolicyDecisionType::NavigationAction || kind == webkit::PolicyDecisionType::NewWindowAction {
                if let Some(nav) = decision.downcast_ref::<webkit::NavigationPolicyDecision>() {
                    if let Some(action) = nav.navigation_action() {
                        if let Some(req) = action.request() {
                            let uri = req.uri().map(|u| u.to_string()).unwrap_or_default();
                            if uri.starts_with("http") || uri.starts_with("mailto:") || uri.starts_with("tel:") {
                                gtk::UriLauncher::new(&uri).launch(None::<&gtk::Window>, None::<&gio::Cancellable>, |_| {});
                                decision.ignore();
                                return true;
                            }
                            if uri.starts_with("about:") || uri.starts_with("data:") {
                                return false;
                            }
                            decision.ignore();
                            return true;
                        }
                    }
                }
            }
            false
        });
        web.connect_load_changed(|w, ev| {
            if ev == webkit::LoadEvent::Finished {
                for js in [FOLD_JS, FIT_JS] {
                    w.evaluate_javascript(js, None, None, None::<&gio::Cancellable>, |_| {});
                }
                let w2 = w.clone();
                glib::timeout_add_local_once(std::time::Duration::from_millis(600), move || {
                    w2.evaluate_javascript(FIT_JS, None, None, None::<&gio::Cancellable>, |_| {});
                });
            }
        });
        web.load_html(&d.html_document, None);
        ui.reader.append(&web);

        // ---------- Unten: Archivieren, Löschen, Antworten, Weiterleiten
        let bottom = hbox(18);
        bottom.add_css_class("m42-bottom-bar");
        bottom.set_halign(gtk::Align::Fill);
        let inner = hbox(28);
        inner.set_halign(gtk::Align::Center);
        inner.set_hexpand(true);
        let archive = icon_button("folder-download-symbolic", "Archivieren");
        let weak = Rc::downgrade(self);
        archive.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.archive_messages(vec![id]);
            }
        });
        let delete = icon_button("user-trash-symbolic", "Löschen (Entf)");
        let weak = Rc::downgrade(self);
        delete.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.delete_messages(vec![id]);
            }
        });
        let reply = gtk::Button::new();
        let rb = hbox(8);
        rb.append(&gtk::Image::from_icon_name("mail-reply-sender-symbolic"));
        rb.append(&label("Antworten", &[]));
        reply.set_child(Some(&rb));
        reply.add_css_class("m42-reply");
        let weak = Rc::downgrade(self);
        reply.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.reply(id, false);
            }
        });
        let reply_all = icon_button("mail-reply-all-symbolic", "Allen antworten");
        let weak = Rc::downgrade(self);
        reply_all.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.reply(id, true);
            }
        });
        let forward = icon_button("mail-forward-symbolic", "Weiterleiten");
        let weak = Rc::downgrade(self);
        forward.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.forward(id);
            }
        });
        inner.append(&archive);
        inner.append(&delete);
        inner.append(&reply);
        inner.append(&reply_all);
        inner.append(&forward);
        bottom.append(&inner);
        ui.reader.append(&bottom);
    }

    fn reader_menu(self: &Rc<Self>, d: &MessageDetail) -> gtk::Popover {
        let id = d.id;
        let pop = gtk::Popover::new();
        let bx = vbox(0);
        bx.set_margin_top(6);
        bx.set_margin_bottom(6);
        let mut entries: Vec<(String, Box<dyn Fn(&Rc<App>)>)> = vec![
            ("Verschieben …".into(), Box::new(move |a: &Rc<App>| a.move_dialog(vec![id]))),
            ("Als Termin eintragen …".into(), Box::new(move |a: &Rc<App>| {
                match a.engine.event_from_message(id) {
                    Ok(draft) => a.event_dialog(draft, Some(id)),
                    Err(e) => a.toast(&plain_error(&e)),
                }
            })),
            ("Absender als Kontakt speichern".into(), Box::new(move |a: &Rc<App>| {
                match a.engine.contact_from_message(id).and_then(|c| a.engine.save_contact(c)) {
                    Ok(_) => a.toast("Kontakt gespeichert."),
                    Err(e) => a.toast(&plain_error(&e)),
                }
            })),
            ("KI: Worum geht's?".into(), Box::new(move |a: &Rc<App>| a.ai_summary(id))),
            ("KI: Antwort vorschlagen".into(), Box::new(move |a: &Rc<App>| a.ai_reply(id))),
            ("Drucken …".into(), Box::new(move |a: &Rc<App>| a.print_message(id))),
        ];
        if matches!(d.unsubscribe, UnsubscribeWay::OneClick | UnsubscribeWay::Mail | UnsubscribeWay::Web) {
            entries.push(("Newsletter abbestellen".into(), Box::new(move |a: &Rc<App>| {
                let engine = a.engine.clone();
                let a2 = a.clone();
                bg(move || engine.unsubscribe(id), move |r| match r {
                    Ok(o) => {
                        if !o.open_url.is_empty() {
                            gtk::UriLauncher::new(&o.open_url).launch(Some(&a2.window), None::<&gio::Cancellable>, |_| {});
                        }
                        a2.toast(&o.message);
                    }
                    Err(e) => a2.toast(&plain_error(&e)),
                });
            })));
        }
        if !d.clean_document.is_empty() && d.clean_document != d.html_document {
            let clean = d.clean_document.clone();
            entries.push(("Aufgeräumt anzeigen".into(), Box::new(move |a: &Rc<App>| a.show_html_window("Aufgeräumt", &clean))));
        }
        for (title, act) in entries {
            let b = text_button(&title, &["flat"]);
            b.child().and_downcast::<gtk::Label>().map(|l| l.set_xalign(0.0));
            let weak = Rc::downgrade(self);
            let p = pop.clone();
            b.connect_clicked(move |_| {
                p.popdown();
                if let Some(a) = weak.upgrade() {
                    act(&a);
                }
            });
            bx.append(&b);
        }
        pop.set_child(Some(&bx));
        pop
    }

    fn pick_calendar_for_hint(self: &Rc<Self>, id: i64, cals: Vec<mail42_core::CalendarInfo>) {
        let dialog = adw::AlertDialog::new(Some("In welchen Kalender?"), None);
        for c in &cals {
            dialog.add_response(&c.id.to_string(), &c.name);
        }
        dialog.add_response("cancel", "Abbrechen");
        dialog.set_close_response("cancel");
        let weak = Rc::downgrade(self);
        dialog.connect_response(None, move |_, resp| {
            let Some(a) = weak.upgrade() else { return };
            let Ok(cal) = resp.parse::<i64>() else { return };
            let engine = a.engine.clone();
            let a2 = a.clone();
            bg(move || engine.enter_event_hint_in(id, cal), move |r| {
                a2.toast(&match r { Ok(_) => "Im Kalender eingetragen.".into(), Err(e) => plain_error(&e) });
                a2.open_message(id);
                a2.refresh_sidebar();
            });
        });
        dialog.present(Some(&self.window));
    }

    // ------------------------------------------------------------ Anhänge

    pub fn open_attachment(self: &Rc<Self>, id: i64, index: u32) {
        let engine = self.engine.clone();
        let a = self.clone();
        bg(
            move || -> Result<std::path::PathBuf, String> {
                let data = engine.attachment(id, index).map_err(|e| e.to_string())?;
                let dir = glib::user_cache_dir().join("Mail42").join("Anhaenge").join(id.to_string());
                std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
                let path = dir.join(safe_name(&data.name));
                std::fs::write(&path, &data.data).map_err(|e| e.to_string())?;
                Ok(path)
            },
            move |r| match r {
                Ok(path) => {
                    let file = gio::File::for_path(&path);
                    gtk::FileLauncher::new(Some(&file)).launch(Some(&a.window), None::<&gio::Cancellable>, |_| {});
                }
                Err(e) => a.toast(&e),
            },
        );
    }

    pub fn save_attachment(self: &Rc<Self>, id: i64, index: u32) {
        let Ok(data) = self.engine.attachment(id, index) else { return };
        let dialog = gtk::FileDialog::new();
        dialog.set_initial_name(Some(&data.name));
        let remembered = self.engine.ui_state("attachment_folder".into());
        if !remembered.is_empty() {
            dialog.set_initial_folder(Some(&gio::File::for_path(&remembered)));
        }
        let a = self.clone();
        dialog.save(Some(&self.window), None::<&gio::Cancellable>, move |r| {
            if let Ok(file) = r {
                if let Some(path) = file.path() {
                    match std::fs::write(&path, &data.data) {
                        Ok(()) => {
                            if let Some(dir) = path.parent() {
                                let _ = a.engine.set_ui_state("attachment_folder".into(), dir.to_string_lossy().to_string());
                            }
                            a.toast("Gespeichert.");
                        }
                        Err(e) => a.toast(&e.to_string()),
                    }
                }
            }
        });
    }

    fn save_all_attachments(self: &Rc<Self>, id: i64, count: u32) {
        let dialog = gtk::FileDialog::new();
        dialog.set_title("Ordner für die Anhänge");
        let remembered = self.engine.ui_state("attachment_folder".into());
        if !remembered.is_empty() {
            dialog.set_initial_folder(Some(&gio::File::for_path(&remembered)));
        }
        let a = self.clone();
        dialog.select_folder(Some(&self.window), None::<&gio::Cancellable>, move |r| {
            let Ok(folder) = r else { return };
            let Some(dir) = folder.path() else { return };
            let mut saved = 0;
            for i in 0..count {
                if let Ok(data) = a.engine.attachment(id, i) {
                    if std::fs::write(dir.join(safe_name(&data.name)), &data.data).is_ok() {
                        saved += 1;
                    }
                }
            }
            let _ = a.engine.set_ui_state("attachment_folder".into(), dir.to_string_lossy().to_string());
            a.toast(&format!("{saved} Anhänge gespeichert."));
        });
    }

    // ------------------------------------------------------------ KI, Drucken

    fn ai_summary(self: &Rc<Self>, id: i64) {
        self.toast("Deep Thought liest …");
        let engine = self.engine.clone();
        let a = self.clone();
        bg(move || engine.ai_summary(id), move |r| match r {
            Ok(ans) => a.show_text_dialog("Worum geht's?", &ans.text, &ans.note),
            Err(e) => a.toast(&plain_error(&e)),
        });
    }

    fn ai_reply(self: &Rc<Self>, id: i64) {
        self.toast("Deep Thought schreibt einen Vorschlag …");
        let engine = self.engine.clone();
        let a = self.clone();
        bg(move || engine.ai_reply(id).and_then(|ans| engine.reply_draft_with(id, ans.text)), move |r| match r {
            Ok(draft) => a.compose(draft),
            Err(e) => a.toast(&plain_error(&e)),
        });
    }

    pub fn show_text_dialog(self: &Rc<Self>, title: &str, text: &str, note: &str) {
        let dialog = adw::AlertDialog::new(Some(title), Some(text));
        if !note.is_empty() {
            dialog.set_body(&format!("{text}\n\n{note}"));
        }
        dialog.add_response("ok", "OK");
        dialog.present(Some(&self.window));
    }

    fn print_message(self: &Rc<Self>, id: i64) {
        match self.engine.print_document(id) {
            Ok(html) => {
                let web = webkit::WebView::new();
                web.load_html(&html, None);
                let win = self.window.clone();
                let keep = web.clone();
                web.connect_load_changed(move |w, ev| {
                    if ev == webkit::LoadEvent::Finished {
                        let op = webkit::PrintOperation::new(w);
                        op.run_dialog(Some(&win));
                        let _ = &keep;
                    }
                });
                // Das unsichtbare Fenster muss leben, bis der Druck vorbereitet ist.
                let holder = gtk::Window::new();
                holder.set_child(Some(&web));
                holder.set_visible(false);
                glib::timeout_add_local_once(std::time::Duration::from_secs(120), move || holder.destroy());
            }
            Err(e) => self.toast(&plain_error(&e)),
        }
    }

    fn show_html_window(self: &Rc<Self>, title: &str, html: &str) {
        let dialog = adw::Dialog::new();
        dialog.set_title(title);
        dialog.set_content_width(820);
        dialog.set_content_height(720);
        let tv = adw::ToolbarView::new();
        tv.add_top_bar(&adw::HeaderBar::new());
        let web = webkit::WebView::new();
        web.set_vexpand(true);
        web.load_html(html, None);
        tv.set_content(Some(&web));
        dialog.set_child(Some(&tv));
        dialog.present(Some(&self.window));
    }
}

fn icon_for(mime: &str, name: &str) -> &'static str {
    let n = name.to_lowercase();
    if mime.starts_with("image/") {
        "image-x-generic-symbolic"
    } else if mime == "application/pdf" || n.ends_with(".pdf") {
        "x-office-document-symbolic"
    } else if n.ends_with(".xlsx") || n.ends_with(".xls") || n.ends_with(".csv") {
        "x-office-spreadsheet-symbolic"
    } else if n.ends_with(".zip") {
        "package-x-generic-symbolic"
    } else {
        "mail-attachment-symbolic"
    }
}

/// Dateiname ohne Pfadteile, damit ein Anhang nie außerhalb des Ordners landet.
fn safe_name(name: &str) -> String {
    let n: String = name
        .chars()
        .map(|c| if matches!(c, '/' | '\\' | '\0') { '_' } else { c })
        .collect();
    let n = n.trim().trim_start_matches('.').to_string();
    if n.is_empty() { "Anhang".into() } else { n }
}
