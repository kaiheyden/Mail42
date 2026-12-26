//! Startseite: Deep Thought mit Nebel, Datum, ruhige Kacheln (wie Android, Kai: übersichtlich und ruhig).

use crate::app::App;
use crate::util::*;
use adw::prelude::*;
use gtk::glib;
use mail42_core::{HomeSize, HomeWidget};
use std::f64::consts::PI;
use std::rc::Rc;

impl App {
    pub fn build_home(self: &Rc<Self>) -> gtk::Widget {
        let dark = self.dark.get();
        let home = match self.engine.home(dark) {
            Ok(h) => h,
            Err(e) => {
                self.toast(&plain_error(&e));
                return label("Startseite nicht verfügbar", &[]).upcast();
            }
        };
        let root = vbox(0);
        root.add_css_class("m42-home");

        let scroller = gtk::ScrolledWindow::new();
        scroller.set_vexpand(true);
        scroller.set_hscrollbar_policy(gtk::PolicyType::Never);
        let clamp = adw::Clamp::new();
        clamp.set_maximum_size(920);
        let col = vbox(18);
        col.set_margin_top(18);
        col.set_margin_bottom(40);
        col.set_margin_start(28);
        col.set_margin_end(28);

        // Kopf: Deep Thought (links, mit Nebel), rechts Abholen und Einstellungen.
        let head = hbox(8);
        let word = self.big_thought_word();
        head.append(&word);
        let sp = gtk::Box::new(gtk::Orientation::Horizontal, 0);
        sp.set_hexpand(true);
        head.append(&sp);
        let refresh = icon_button("view-refresh-symbolic", "Mails abholen");
        let weak = Rc::downgrade(self);
        refresh.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.sync_now();
            }
        });
        let gear = icon_button("emblem-system-symbolic", "Einstellungen");
        let weak = Rc::downgrade(self);
        gear.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.open_settings();
            }
        });
        head.append(&refresh);
        head.append(&gear);
        col.append(&head);

        let date = label(&home.date_label, &["m42-home-date"]);
        col.append(&date);
        if !home.brief.is_empty() {
            let b = label(&home.brief, &["m42-home-date"]);
            b.set_wrap(true);
            col.append(&b);
        }

        // Schnellknöpfe ohne Rahmen.
        let quick = hbox(6);
        for (icon, text, what) in [
            ("mail-unread-symbolic", "Mails", 0),
            ("document-edit-symbolic", "Neue Mail", 1),
            ("x-office-calendar-symbolic", "Kalender", 2),
        ] {
            let b = gtk::Button::new();
            b.add_css_class("m42-home-link");
            let r = hbox(10);
            r.append(&gtk::Image::from_icon_name(icon));
            r.append(&label(text, &[]));
            b.set_child(Some(&r));
            let weak = Rc::downgrade(self);
            b.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    match what {
                        0 => a.open_mailbox("all-inboxes"),
                        1 => a.compose_new(),
                        _ => a.show_calendar(),
                    }
                }
            });
            quick.append(&b);
        }
        col.append(&quick);

        // Deep Thought schlägt vor (regelbasiert, ohne KI-Kosten).
        let suggestions = self.engine.big_thought_suggestions(2).unwrap_or_default();
        for s in suggestions {
            let card = hbox(16);
            card.add_css_class("m42-suggest");
            let c = vbox(4);
            c.set_hexpand(true);
            let t = hbox(8);
            t.append(&dot("#FF8A1F", 9));
            t.append(&label("DEEP THOUGHT SCHLÄGT VOR", &["m42-suggest-title"]));
            c.append(&t);
            let title = label(&s.title, &["m42-tile-text"]);
            title.add_css_class("heading");
            title.set_wrap(true);
            c.append(&title);
            let d = label(&s.detail, &["m42-tile-hint"]);
            d.set_wrap(true);
            c.append(&d);
            card.append(&c);
            if !s.action_label.is_empty() && s.message_id > 0 {
                let go = text_button(&s.action_label, &["m42-brand-pill"]);
                go.set_valign(gtk::Align::Center);
                let weak = Rc::downgrade(self);
                let mid = s.message_id;
                let kind = s.kind.clone();
                go.connect_clicked(move |_| {
                    let Some(a) = weak.upgrade() else { return };
                    if kind.contains("event") || kind.contains("termin") || kind.contains("calendar") {
                        let engine = a.engine.clone();
                        let a2 = a.clone();
                        bg(move || engine.enter_event_hint(mid), move |r| {
                            a2.toast(&match r { Ok(_) => "Im Kalender eingetragen.".into(), Err(e) => plain_error(&e) });
                            a2.show_home();
                        });
                    } else {
                        a.open_mailbox("all-inboxes");
                        a.open_message(mid);
                    }
                });
                card.append(&go);
            }
            let x = icon_button("window-close-symbolic", "Ausblenden");
            let weak = Rc::downgrade(self);
            let key = s.key.clone();
            x.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    let _ = a.engine.dismiss_suggestion(key.clone());
                    a.show_home();
                }
            });
            card.append(&x);
            col.append(&card);
        }

        // Kacheln: große und mittlere über die ganze Breite, kleine zu zweit.
        let grid = gtk::Grid::new();
        grid.set_column_spacing(14);
        grid.set_row_spacing(14);
        grid.set_column_homogeneous(true);
        let (mut row, mut colx) = (0, 0);
        for w in &home.widgets {
            let tile = self.home_tile(w);
            match w.size {
                HomeSize::Small => {
                    grid.attach(&tile, colx, row, 1, 1);
                    colx += 1;
                    if colx == 2 {
                        colx = 0;
                        row += 1;
                    }
                }
                _ => {
                    if colx == 1 {
                        row += 1;
                        colx = 0;
                    }
                    grid.attach(&tile, 0, row, 2, 1);
                    row += 1;
                }
            }
        }
        col.append(&grid);

        // Kleines 42 als Abschluss.
        let foot = label("42", &["m42-tile-hint"]);
        foot.set_halign(gtk::Align::Center);
        foot.set_margin_top(20);
        foot.set_opacity(0.5);
        col.append(&foot);

        clamp.set_child(Some(&col));
        scroller.set_child(Some(&clamp));
        // Blau-oranger Nebel, der langsam über die Kacheln wabert (Kai, alle Plattformen).
        let overlay = gtk::Overlay::new();
        overlay.set_vexpand(true);
        overlay.set_child(Some(&self.home_halo()));
        overlay.add_overlay(&scroller);
        root.append(&overlay);
        root.upcast()
    }

    fn home_tile(self: &Rc<Self>, w: &HomeWidget) -> gtk::Widget {
        let b = gtk::Button::new();
        b.add_css_class("flat");
        b.add_css_class("m42-tile");
        let c = vbox(6);
        c.append(&label(&w.title.to_uppercase(), &["m42-tile-title"]));
        if w.kind == "calendar" || w.kind == "news" {
            if w.cards.is_empty() {
                c.append(&label(&w.empty_text, &["m42-tile-hint"]));
            }
            for card in w.cards.iter().take(5) {
                let r = hbox(12);
                r.append(&dot("#4A7BFF", 7));
                let t = label(&card.time, &["m42-tile-hint"]);
                t.set_width_chars(14);
                r.append(&t);
                r.append(&line(&card.title, &["m42-tile-text"]));
                c.append(&r);
            }
        } else {
            if w.count > 0 {
                c.append(&label(&w.count.to_string(), &["m42-tile-count"]));
                if !w.caption.is_empty() {
                    c.append(&label(&w.caption, &["m42-tile-text"]));
                }
                let hint = if !w.people.is_empty() { &w.people } else { &w.hint };
                if !hint.is_empty() {
                    let h = label(hint, &["m42-tile-hint"]);
                    h.set_wrap(true);
                    c.append(&h);
                }
            } else {
                let e = label(&w.empty_text, &["m42-tile-hint"]);
                e.set_margin_top(8);
                c.append(&e);
            }
        }
        b.set_child(Some(&c));
        let key = w.mailbox_key.clone();
        let kind = w.kind.clone();
        let weak = Rc::downgrade(self);
        b.connect_clicked(move |_| {
            let Some(a) = weak.upgrade() else { return };
            if kind == "calendar" {
                a.show_calendar();
            } else if !key.is_empty() {
                a.open_mailbox(&key);
            } else {
                a.open_mailbox("all-inboxes");
            }
        });
        b.upcast()
    }

    /// Weicher Halo hinter der Startseite: zwei blaue und zwei orange Lichtwolken,
    /// die langsam treiben (wie am Mac). Läuft nur, solange die Startseite zu sehen
    /// ist, und zeichnet höchstens 30-mal pro Sekunde.
    fn home_halo(self: &Rc<Self>) -> gtk::Widget {
        let area = gtk::DrawingArea::new();
        area.set_hexpand(true);
        area.set_vexpand(true);
        area.set_can_target(false);
        let start = std::time::Instant::now();
        let dark = self.dark.get();
        // (Farbe, Grundposition x/y als Anteil, Größe als Anteil, Tempo, Phase)
        const BLOBS: [((f64, f64, f64), f64, f64, f64, f64, f64); 4] = [
            ((0x58 as f64 / 255.0, 0xB4 as f64 / 255.0, 1.0), 0.22, 0.30, 0.55, 0.045, 0.0),
            ((0x3B as f64 / 255.0, 0x7B as f64 / 255.0, 1.0), 0.78, 0.72, 0.60, 0.038, 2.1),
            ((1.0, 0x8A as f64 / 255.0, 0x1F as f64 / 255.0), 0.75, 0.25, 0.50, 0.052, 4.0),
            ((1.0, 0xB2 as f64 / 255.0, 0x5C as f64 / 255.0), 0.28, 0.78, 0.48, 0.041, 5.3),
        ];
        area.set_draw_func(move |_, cr, w, h| {
            let t = start.elapsed().as_secs_f64();
            let (w, h) = (w as f64, h as f64);
            let base = w.max(h);
            let alpha = if dark { 0.22 } else { 0.16 };
            for ((r, g, b), bx, by, size, speed, phase) in BLOBS {
                let a = t * speed * 2.0 * PI + phase;
                let x = w * (bx + 0.10 * a.cos());
                let y = h * (by + 0.08 * (a * 1.3).sin());
                let rad = base * size * (0.92 + 0.08 * (a * 0.7).sin());
                let grad = gtk::cairo::RadialGradient::new(x, y, 0.0, x, y, rad);
                grad.add_color_stop_rgba(0.0, r, g, b, alpha);
                grad.add_color_stop_rgba(0.5, r, g, b, alpha * 0.45);
                grad.add_color_stop_rgba(1.0, r, g, b, 0.0);
                let _ = cr.set_source(&grad);
                cr.rectangle(0.0, 0.0, w, h);
                let _ = cr.fill();
            }
        });
        let last = std::cell::Cell::new(0i64);
        area.add_tick_callback(move |w, clock| {
            let now = clock.frame_time();
            if w.is_mapped() && now - last.get() >= 33_000 {
                last.set(now);
                w.queue_draw();
            }
            glib::ControlFlow::Continue
        });
        area.upcast()
    }

    /// Schriftzug „Deep Thought“ mit langsam treibendem Nebel und orangem Rand (wie ein schwarzes Loch).
    /// Klick öffnet das Gespräch mit Deep Thought.
    fn big_thought_word(self: &Rc<Self>) -> gtk::Widget {
        let overlay = gtk::Overlay::new();
        let nebula = gtk::DrawingArea::new();
        nebula.set_content_width(300);
        nebula.set_content_height(70);
        let start = std::time::Instant::now();
        let calm = !self.fun.get();
        let dark = self.dark.get();
        nebula.set_draw_func(move |_, cr, w, h| {
            let t = start.elapsed().as_secs_f64();
            let (w, h) = (w as f64, h as f64);
            let cx = w * 0.32;
            let cy = h * 0.5;
            for i in 0..5 {
                let a = t * if calm { 0.05 } else { 0.12 } + i as f64 * 1.3;
                let x = cx + a.cos() * 40.0;
                let y = cy + a.sin() * 9.0;
                let r = 70.0 + (i as f64 * 7.0);
                let g = gtk::cairo::RadialGradient::new(x, y, 2.0, x, y, r);
                let alpha = if dark { 0.18 } else { 0.22 };
                g.add_color_stop_rgba(0.0, 1.0, 0.55, 0.12, alpha);
                g.add_color_stop_rgba(0.55, 0.9, 0.35, 0.05, alpha * 0.4);
                g.add_color_stop_rgba(1.0, 0.0, 0.0, 0.0, 0.0);
                let _ = cr.set_source(&g);
                cr.save().ok();
                cr.translate(x, y);
                cr.scale(1.0, 0.32);
                cr.arc(0.0, 0.0, r, 0.0, 2.0 * PI);
                cr.restore().ok();
                let _ = cr.fill();
            }
        });
        let last = std::cell::Cell::new(0i64);
        nebula.add_tick_callback(move |w, clock| {
            let now = clock.frame_time();
            if w.is_mapped() && now - last.get() >= 33_000 {
                last.set(now);
                w.queue_draw();
            }
            glib::ControlFlow::Continue
        });
        overlay.set_child(Some(&nebula));
        let word = gtk::Button::with_label("Deep Thought");
        word.add_css_class("flat");
        word.add_css_class("m42-bt-word");
        word.set_halign(gtk::Align::Start);
        word.set_valign(gtk::Align::Center);
        word.set_margin_start(10);
        let weak = Rc::downgrade(self);
        word.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.show_big_thought();
            }
        });
        overlay.add_overlay(&word);
        overlay.upcast()
    }
}
