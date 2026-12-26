//! Deep Thought: Gespräch mit der KI über Mails und Kalender. Änderungen (senden, löschen, verschieben,
//! Termine) kommen immer erst als Bestätigungskarte.

use crate::app::App;
use crate::util::*;
use adw::prelude::*;
use gtk::glib;
use mail42_core::AiChatTurn;
use std::rc::Rc;

impl App {
    pub fn build_big_thought(self: &Rc<Self>) -> gtk::Widget {
        let root = vbox(0);
        root.add_css_class("m42-bt");
        let strip = hbox(6);
        strip.add_css_class("m42-strip");
        let back = icon_button("go-previous-symbolic", "Zurück");
        let weak = Rc::downgrade(self);
        back.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.show_home();
            }
        });
        strip.append(&back);
        let title = label("DEEP THOUGHT", &["m42-account-label"]);
        title.set_margin_start(10);
        strip.append(&title);
        let sp = gtk::Box::new(gtk::Orientation::Horizontal, 0);
        sp.set_hexpand(true);
        strip.append(&sp);
        let clear_btn = text_button("Neues Gespräch", &["flat"]);
        let weak = Rc::downgrade(self);
        clear_btn.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.bt_turns.borrow_mut().clear();
                a.show_big_thought();
            }
        });
        strip.append(&clear_btn);
        let mail = icon_button("mail-unread-symbolic", "Zu den Mails");
        let weak = Rc::downgrade(self);
        mail.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.show_mail();
            }
        });
        strip.append(&mail);
        root.append(&strip);

        let scroller = gtk::ScrolledWindow::new();
        scroller.set_vexpand(true);
        scroller.set_hscrollbar_policy(gtk::PolicyType::Never);
        let clamp = adw::Clamp::new();
        clamp.set_maximum_size(820);
        let talk = vbox(14);
        talk.set_margin_top(24);
        talk.set_margin_bottom(24);
        talk.set_margin_start(24);
        talk.set_margin_end(24);
        clamp.set_child(Some(&talk));
        scroller.set_child(Some(&clamp));
        root.append(&scroller);

        let turns = self.bt_turns.borrow().clone();
        if turns.is_empty() {
            let hello = label("Frag mich etwas zu deinen Mails oder Terminen.", &["title-2"]);
            hello.set_wrap(true);
            hello.set_margin_top(40);
            talk.append(&hello);
            let ideas = vbox(6);
            ideas.set_margin_top(10);
            for idea in [
                "Was ist heute wichtig?",
                "Welche Mails warten auf meine Antwort?",
                "Was steht diese Woche im Kalender?",
                "Fasse die ungelesenen Mails zusammen.",
            ] {
                let b = text_button(idea, &["flat"]);
                b.set_halign(gtk::Align::Start);
                let weak = Rc::downgrade(self);
                let q = idea.to_string();
                b.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        a.ask_big_thought(q.clone());
                    }
                });
                ideas.append(&b);
            }
            talk.append(&ideas);
            if !self.engine.settings().ai_enabled {
                let off = label("Die KI ist ausgeschaltet. Einschalten: Einstellungen › KI.", &["m42-reader-meta"]);
                off.set_margin_top(12);
                talk.append(&off);
            }
        }
        for t in &turns {
            let l = label(&t.text, &[if t.from_me { "m42-bt-me" } else { "m42-bt-it" }]);
            l.set_wrap(true);
            l.set_selectable(true);
            l.set_halign(if t.from_me { gtk::Align::End } else { gtk::Align::Start });
            l.set_max_width_chars(70);
            talk.append(&l);
        }
        let pending = self.engine.ui_state("linux_bt_pending".into());
        if let Some((action, text)) = pending.split_once('\u{1f}') {
            let card = vbox(8);
            card.add_css_class("m42-bt-confirm");
            let l = label(text, &[]);
            l.set_wrap(true);
            card.append(&l);
            let row = hbox(8);
            let yes = text_button("Ja, ausführen", &["m42-brand-pill"]);
            let no = text_button("Nein", &["flat", "m42-pill"]);
            let weak = Rc::downgrade(self);
            let act = action.to_string();
            yes.connect_clicked(move |_| {
                let Some(a) = weak.upgrade() else { return };
                let _ = a.engine.set_ui_state("linux_bt_pending".into(), String::new());
                let engine = a.engine.clone();
                let act = act.clone();
                let a2 = a.clone();
                bg(move || engine.ai_confirm(act), move |r| {
                    let text = match r { Ok(t) => t, Err(e) => plain_error(&e) };
                    a2.bt_turns.borrow_mut().push(AiChatTurn { from_me: false, text });
                    a2.show_big_thought();
                    a2.after_change();
                });
            });
            let weak = Rc::downgrade(self);
            no.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    let _ = a.engine.set_ui_state("linux_bt_pending".into(), String::new());
                    a.bt_turns.borrow_mut().push(AiChatTurn { from_me: false, text: "Gut, ich lasse es.".into() });
                    a.show_big_thought();
                }
            });
            row.append(&yes);
            row.append(&no);
            card.append(&row);
            talk.append(&card);
        }

        let input_row = hbox(8);
        input_row.set_margin_start(24);
        input_row.set_margin_end(24);
        input_row.set_margin_bottom(18);
        input_row.set_margin_top(8);
        let entry = gtk::Entry::new();
        entry.set_placeholder_text(Some("Frag Deep Thought …"));
        entry.add_css_class("m42-bt-entry");
        entry.set_hexpand(true);
        let send = icon_button("mail-send-symbolic", "Fragen");
        input_row.append(&entry);
        input_row.append(&send);
        let iclamp = adw::Clamp::new();
        iclamp.set_maximum_size(820);
        iclamp.set_child(Some(&input_row));
        root.append(&iclamp);
        let weak = Rc::downgrade(self);
        let e = entry.clone();
        let ask = move || {
            if let Some(a) = weak.upgrade() {
                let q = e.text().trim().to_string();
                if !q.is_empty() {
                    a.ask_big_thought(q);
                }
            }
        };
        let ask2 = ask.clone();
        entry.connect_activate(move |_| ask2());
        send.connect_clicked(move |_| ask());
        let adj = scroller.vadjustment();
        glib::idle_add_local_once(move || adj.set_value(adj.upper()));
        let e = entry.clone();
        glib::idle_add_local_once(move || {
            e.grab_focus();
        });
        root.upcast()
    }

    fn ask_big_thought(self: &Rc<Self>, question: String) {
        self.bt_turns.borrow_mut().push(AiChatTurn { from_me: true, text: question });
        self.bt_turns.borrow_mut().push(AiChatTurn { from_me: false, text: "Deep Thought denkt nach …".into() });
        self.show_big_thought();
        let turns: Vec<AiChatTurn> = {
            let t = self.bt_turns.borrow();
            t[..t.len() - 1].to_vec()
        };
        let engine = self.engine.clone();
        let a = self.clone();
        bg(move || engine.ai_chat(turns), move |r| {
            a.bt_turns.borrow_mut().pop();
            match r {
                Ok(ans) => {
                    let mut text = ans.text.clone();
                    if !ans.note.is_empty() {
                        text = format!("{text}\n\n{}", ans.note);
                    }
                    a.bt_turns.borrow_mut().push(AiChatTurn { from_me: false, text });
                    if !ans.action.is_empty() {
                        let _ = a.engine.set_ui_state("linux_bt_pending".into(), format!("{}\u{1f}{}", ans.action, ans.action_text));
                    }
                }
                Err(e) => a.bt_turns.borrow_mut().push(AiChatTurn { from_me: false, text: plain_error(&e) }),
            }
            if a.stack.visible_child_name().as_deref() == Some("bigthought") {
                a.show_big_thought();
            }
        });
    }
}
