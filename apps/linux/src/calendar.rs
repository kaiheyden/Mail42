//! Kalender: Monatsansicht mit Tagesliste rechts, Termin anlegen und bearbeiten.

use crate::app::App;
use crate::util::*;
use adw::prelude::*;
use chrono::{Datelike, Local, NaiveDate, NaiveTime, TimeZone, Timelike};
use mail42_core::{EventDraft, RepeatRule};
use std::cell::Cell;
use std::rc::Rc;

thread_local! {
    static SHOWN: Cell<(i32, u32)> = const { Cell::new((0, 0)) };
    static PICKED: Cell<i64> = const { Cell::new(0) };
}

impl App {
    pub fn build_calendar(self: &Rc<Self>) -> gtk::Widget {
        let (mut year, mut month) = SHOWN.with(|s| s.get());
        if year == 0 {
            let now = Local::now();
            year = now.year();
            month = now.month();
        }
        let cal = match self.engine.calendar_month(year, month) {
            Ok(c) => c,
            Err(e) => {
                self.toast(&plain_error(&e));
                return label("Kalender nicht verfügbar", &[]).upcast();
            }
        };
        let root = vbox(0);
        root.add_css_class("m42-root");
        let strip = hbox(6);
        strip.add_css_class("m42-strip");
        let back = icon_button("go-previous-symbolic", "Zu den Mails");
        let weak = Rc::downgrade(self);
        back.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.show_mail();
            }
        });
        strip.append(&back);
        let title = label(&cal.title.to_uppercase(), &["m42-account-label"]);
        title.set_margin_start(10);
        strip.append(&title);
        let sp = gtk::Box::new(gtk::Orientation::Horizontal, 0);
        sp.set_hexpand(true);
        strip.append(&sp);
        let prev = icon_button("go-previous-symbolic", "Voriger Monat");
        let today = text_button("Heute", &["flat"]);
        let next = icon_button("go-next-symbolic", "Nächster Monat");
        let add = icon_button("list-add-symbolic", "Neuer Termin");
        let sync = icon_button("view-refresh-symbolic", "Kalender abgleichen");
        let home = icon_button("go-home-symbolic", "Startseite");
        for b in [&prev, &today, &next, &add, &sync, &home] {
            strip.append(b);
        }
        root.append(&strip);
        let (py, pm, ny, nm) = (cal.prev_year, cal.prev_month, cal.next_year, cal.next_month);
        let weak = Rc::downgrade(self);
        prev.connect_clicked(move |_| {
            SHOWN.with(|s| s.set((py, pm)));
            if let Some(a) = weak.upgrade() {
                a.show_calendar();
            }
        });
        let weak = Rc::downgrade(self);
        next.connect_clicked(move |_| {
            SHOWN.with(|s| s.set((ny, nm)));
            if let Some(a) = weak.upgrade() {
                a.show_calendar();
            }
        });
        let weak = Rc::downgrade(self);
        today.connect_clicked(move |_| {
            SHOWN.with(|s| s.set((0, 0)));
            PICKED.with(|p| p.set(0));
            if let Some(a) = weak.upgrade() {
                a.show_calendar();
            }
        });
        let weak = Rc::downgrade(self);
        add.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                let at = PICKED.with(|p| p.get());
                let start = if at > 0 { at + 9 * 3600 } else { Local::now().timestamp() };
                match a.engine.new_event(start) {
                    Ok(d) => a.event_dialog(d, None),
                    Err(e) => a.toast(&plain_error(&e)),
                }
            }
        });
        let weak = Rc::downgrade(self);
        sync.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                let engine = a.engine.clone();
                let a2 = a.clone();
                bg(move || engine.sync_calendars(), move |r| {
                    a2.toast(&match r { Ok(t) => if t.is_empty() { "Kalender abgeglichen.".into() } else { t }, Err(e) => plain_error(&e) });
                    a2.show_calendar();
                });
            }
        });
        let weak = Rc::downgrade(self);
        home.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.show_home();
            }
        });

        let body = hbox(8);
        body.set_vexpand(true);
        let panel = vbox(4);
        panel.add_css_class("m42-page");
        panel.set_hexpand(true);
        let grid = gtk::Grid::new();
        grid.set_column_homogeneous(true);
        grid.set_row_homogeneous(false);
        grid.set_margin_start(16);
        grid.set_margin_end(16);
        grid.set_margin_top(12);
        grid.set_column_spacing(4);
        grid.set_row_spacing(4);
        for (i, wd) in cal.weekdays.iter().enumerate() {
            let l = label(wd, &["m42-cal-weekday"]);
            l.set_halign(gtk::Align::Center);
            grid.attach(&l, i as i32, 0, 1, 1);
        }
        let mut picked = PICKED.with(|p| p.get());
        if picked == 0 || !cal.days.iter().any(|d| d.start == picked) {
            picked = cal.days.iter().find(|d| d.today).or_else(|| cal.days.iter().find(|d| d.in_month)).map(|d| d.start).unwrap_or(0);
        }
        for (i, day) in cal.days.iter().enumerate() {
            let b = gtk::Button::new();
            b.add_css_class("flat");
            b.add_css_class("m42-cal-day");
            if day.today {
                b.add_css_class("today");
            }
            if !day.in_month {
                b.add_css_class("other");
            }
            if day.start == picked {
                b.add_css_class("picked");
            }
            let c = vbox(2);
            c.set_valign(gtk::Align::Start);
            c.append(&label(&day.day.to_string(), &["m42-cal-num"]));
            for ev in day.events.iter().take(3) {
                let e = line(&format!("{} {}", if ev.all_day { "" } else { &ev.time_label }, ev.title).trim().to_string(), &["m42-cal-event"]);
                let col = if ev.color.is_empty() { "#4A7BFF".to_string() } else { ev.color.clone() };
                let (r, g, bl, _) = rgba(&col);
                let css = gtk::CssProvider::new();
                css.load_from_string(&format!("label {{ background: rgba({},{},{},0.16); }}", (r * 255.0) as u8, (g * 255.0) as u8, (bl * 255.0) as u8));
                #[allow(deprecated)]
                e.style_context().add_provider(&css, gtk::STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
                c.append(&e);
            }
            if day.events.len() > 3 {
                c.append(&label(&format!("+{}", day.events.len() - 3), &["m42-cal-event"]));
            }
            b.set_child(Some(&c));
            let start = day.start;
            let weak = Rc::downgrade(self);
            b.connect_clicked(move |_| {
                PICKED.with(|p| p.set(start));
                if let Some(a) = weak.upgrade() {
                    a.show_calendar();
                }
            });
            // Doppelklick: neuer Termin an diesem Tag.
            let dbl = gtk::GestureClick::new();
            let weak = Rc::downgrade(self);
            dbl.connect_pressed(move |_, n, _, _| {
                if n == 2 {
                    if let Some(a) = weak.upgrade() {
                        if let Ok(d) = a.engine.new_event(start + 9 * 3600) {
                            a.event_dialog(d, None);
                        }
                    }
                }
            });
            b.add_controller(dbl);
            grid.attach(&b, (i % 7) as i32, 1 + (i / 7) as i32, 1, 1);
        }
        let sc = gtk::ScrolledWindow::new();
        sc.set_vexpand(true);
        sc.set_child(Some(&grid));
        panel.append(&sc);
        body.append(&panel);

        // Rechts: Termine des gewählten Tages.
        let side = vbox(6);
        side.add_css_class("m42-page");
        side.set_size_request(340, -1);
        if let Some(day) = cal.days.iter().find(|d| d.start == picked) {
            let t = label(&day.label, &["title-3"]);
            t.set_margin_start(18);
            t.set_margin_top(16);
            side.append(&t);
            if day.events.is_empty() {
                let l = label("Keine Termine. Doppelklick auf einen Tag legt einen an.", &["m42-empty"]);
                l.set_wrap(true);
                l.set_margin_start(18);
                l.set_margin_end(18);
                side.append(&l);
            }
            for ev in &day.events {
                let b = gtk::Button::new();
                b.add_css_class("flat");
                let r = hbox(10);
                r.set_margin_start(8);
                r.append(&dot(if ev.color.is_empty() { "#4A7BFF" } else { &ev.color }, 9));
                let c = vbox(2);
                c.append(&label(if ev.all_day { "Ganztägig" } else { &ev.time_label }, &["m42-reader-meta"]));
                let tl = label(&ev.title, &["heading"]);
                tl.set_wrap(true);
                c.append(&tl);
                if !ev.location.is_empty() {
                    c.append(&label(&ev.location, &["m42-reader-meta"]));
                }
                if !ev.calendar_name.is_empty() {
                    c.append(&label(&ev.calendar_name, &["m42-date"]));
                }
                r.append(&c);
                b.set_child(Some(&r));
                let (id, start) = (ev.id, ev.start);
                let weak = Rc::downgrade(self);
                b.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        a.edit_event_dialog(id, start);
                    }
                });
                side.append(&b);
            }
        }
        body.append(&side);
        root.append(&body);
        SHOWN.with(|s| s.set((cal.year, cal.month)));
        root.upcast()
    }

    pub fn edit_event_dialog(self: &Rc<Self>, event_id: i64, start: i64) {
        let draft = self.engine.edit_occurrence(event_id, start).or_else(|_| self.engine.edit_event(event_id));
        match draft {
            Ok(d) => self.event_dialog(d, None),
            Err(e) => self.toast(&plain_error(&e)),
        }
    }

    /// Termin anlegen oder bearbeiten. `from_message`: Termin aus einer Mail (Hinweis wird danach erledigt).
    pub fn event_dialog(self: &Rc<Self>, draft: EventDraft, from_message: Option<i64>) {
        let dialog = adw::Dialog::new();
        dialog.set_title(if draft.id > 0 { "Termin" } else { "Neuer Termin" });
        dialog.set_content_width(480);
        dialog.set_content_height(640);
        let tv = adw::ToolbarView::new();
        let header = adw::HeaderBar::new();
        let save = gtk::Button::with_label("Sichern");
        save.add_css_class("suggested-action");
        header.pack_end(&save);
        tv.add_top_bar(&header);
        let page = adw::PreferencesPage::new();
        let g = adw::PreferencesGroup::new();
        let title = adw::EntryRow::new();
        title.set_title("Titel");
        title.set_text(&draft.title);
        g.add(&title);
        let all_day = adw::SwitchRow::new();
        all_day.set_title("Ganztägig");
        all_day.set_active(draft.all_day);
        g.add(&all_day);
        let start = Local.timestamp_opt(draft.start, 0).single().unwrap_or_else(Local::now);
        let end = Local.timestamp_opt(draft.end, 0).single().unwrap_or(start);
        let date = adw::EntryRow::new();
        date.set_title("Datum (TT.MM.JJJJ)");
        date.set_text(&start.format("%d.%m.%Y").to_string());
        let from = adw::EntryRow::new();
        from.set_title("Beginn (HH:MM)");
        from.set_text(&start.format("%H:%M").to_string());
        let to = adw::EntryRow::new();
        to.set_title("Ende (HH:MM)");
        to.set_text(&end.format("%H:%M").to_string());
        g.add(&date);
        g.add(&from);
        g.add(&to);
        let location = adw::EntryRow::new();
        location.set_title("Ort");
        location.set_text(&draft.location);
        g.add(&location);
        page.add(&g);

        let g2 = adw::PreferencesGroup::new();
        let cals = self.engine.event_target_calendars().or_else(|_| self.engine.calendars()).unwrap_or_default();
        let cal_row = adw::ComboRow::new();
        cal_row.set_title("Kalender");
        cal_row.set_model(Some(&gtk::StringList::new(&cals.iter().map(|c| c.name.as_str()).collect::<Vec<_>>())));
        if let Some(p) = cals.iter().position(|c| c.id == draft.calendar_id) {
            cal_row.set_selected(p as u32);
        }
        g2.add(&cal_row);
        let choices = self.engine.reminder_choices(draft.reminder_minutes);
        let rem = adw::ComboRow::new();
        rem.set_title("Erinnerung");
        rem.set_model(Some(&gtk::StringList::new(&choices.iter().map(|c| c.label.as_str()).collect::<Vec<_>>())));
        if let Some(p) = choices.iter().position(|c| c.minutes == draft.reminder_minutes) {
            rem.set_selected(p as u32);
        }
        g2.add(&rem);
        let repeats = [
            (RepeatRule::None, "Nie"),
            (RepeatRule::Daily, "Täglich"),
            (RepeatRule::Weekly, "Wöchentlich"),
            (RepeatRule::EveryTwoWeeks, "Alle zwei Wochen"),
            (RepeatRule::Monthly, "Monatlich"),
            (RepeatRule::Yearly, "Jährlich"),
        ];
        let rep = adw::ComboRow::new();
        rep.set_title("Wiederholen");
        rep.set_model(Some(&gtk::StringList::new(&repeats.iter().map(|r| r.1).collect::<Vec<_>>())));
        if let Some(p) = repeats.iter().position(|r| r.0 == draft.repeat) {
            rep.set_selected(p as u32);
        }
        if draft.repeat == RepeatRule::Custom {
            rep.set_sensitive(false);
            rep.set_subtitle("Eigene Regel (bleibt so)");
        }
        g2.add(&rep);
        let invite = adw::EntryRow::new();
        invite.set_title("Einladen (Adressen, mit Komma)");
        invite.set_text(&draft.attendees.iter().map(|a| a.email.clone()).collect::<Vec<_>>().join(", "));
        if draft.can_invite {
            g2.add(&invite);
        }
        page.add(&g2);

        let g3 = adw::PreferencesGroup::new();
        g3.set_title("Notizen");
        let notes = gtk::TextView::new();
        notes.set_wrap_mode(gtk::WrapMode::WordChar);
        notes.buffer().set_text(&draft.notes);
        notes.add_css_class("card");
        notes.set_size_request(-1, 90);
        notes.set_top_margin(8);
        notes.set_left_margin(8);
        g3.add(&notes);
        page.add(&g3);

        if draft.id > 0 {
            let g4 = adw::PreferencesGroup::new();
            let del = gtk::Button::with_label("Termin löschen");
            del.add_css_class("destructive-action");
            del.add_css_class("pill");
            del.set_halign(gtk::Align::Center);
            g4.add(&del);
            page.add(&g4);
            let weak = Rc::downgrade(self);
            let d = dialog.clone();
            let (id, occ, series) = (draft.id, draft.occurrence, draft.series_id > 0 || draft.repeat != RepeatRule::None);
            del.connect_clicked(move |_| {
                let Some(a) = weak.upgrade() else { return };
                let r = if series && occ > 0 { a.engine.delete_occurrence_and_cancel(id, occ) } else { a.engine.delete_event_and_cancel(id) };
                match r {
                    Ok(o) => {
                        if !o.message.is_empty() {
                            a.toast(&o.message);
                        }
                        d.close();
                        a.refresh_after_calendar();
                    }
                    Err(e) => a.toast(&plain_error(&e)),
                }
            });
        }
        tv.set_content(Some(&page));
        dialog.set_child(Some(&tv));

        let weak = Rc::downgrade(self);
        let d = dialog.clone();
        save.connect_clicked(move |_| {
            let Some(a) = weak.upgrade() else { return };
            let mut ev = draft.clone();
            ev.title = title.text().trim().to_string();
            if ev.title.is_empty() {
                a.toast("Bitte einen Titel eintragen.");
                return;
            }
            let Some(day) = NaiveDate::parse_from_str(date.text().trim(), "%d.%m.%Y").ok() else {
                a.toast("Datum bitte als TT.MM.JJJJ.");
                return;
            };
            ev.all_day = all_day.is_active();
            let t = |e: &adw::EntryRow, def: NaiveTime| NaiveTime::parse_from_str(e.text().trim(), "%H:%M").unwrap_or(def);
            let (s, e) = if ev.all_day {
                (day.and_hms_opt(0, 0, 0).unwrap(), day.succ_opt().unwrap_or(day).and_hms_opt(0, 0, 0).unwrap())
            } else {
                let st = t(&from, NaiveTime::from_hms_opt(start.hour(), start.minute(), 0).unwrap());
                let mut en = day.and_time(t(&to, st));
                if en <= day.and_time(st) {
                    en = day.and_time(st) + chrono::Duration::hours(1);
                }
                (day.and_time(st), en)
            };
            ev.start = Local.from_local_datetime(&s).single().map(|x| x.timestamp()).unwrap_or(ev.start);
            ev.end = Local.from_local_datetime(&e).single().map(|x| x.timestamp()).unwrap_or(ev.end);
            ev.location = location.text().to_string();
            let b = notes.buffer();
            ev.notes = b.text(&b.start_iter(), &b.end_iter(), false).to_string();
            if let Some(c) = cals.get(cal_row.selected() as usize) {
                ev.calendar_id = c.id;
            }
            if let Some(c) = choices.get(rem.selected() as usize) {
                ev.reminder_minutes = c.minutes;
            }
            if rep.is_sensitive() {
                if let Some(r) = repeats.get(rep.selected() as usize) {
                    ev.repeat = r.0;
                }
            }
            let emails: Vec<String> = invite.text().split([',', ';']).map(|x| x.trim().to_string()).filter(|x| x.contains('@')).collect();
            let had: Vec<String> = ev.attendees.iter().map(|x| x.email.clone()).collect();
            ev.attendees.retain(|x| emails.contains(&x.email));
            for m in emails.iter().filter(|m| !had.contains(m)) {
                ev.attendees.push(mail42_core::Attendee { name: String::new(), email: m.clone(), status: String::new(), status_label: String::new() });
            }
            let result = if ev.can_invite && !ev.attendees.is_empty() {
                a.engine.save_event_and_invite(ev).map(|o| o.message)
            } else {
                a.engine.save_event(ev).map(|_| String::new())
            };
            match result {
                Ok(msg) => {
                    d.close();
                    a.toast(if msg.is_empty() { "Termin gesichert." } else { &msg });
                    if let Some(mid) = from_message {
                        let _ = a.engine.dismiss_event_hint(mid);
                        if a.open_id.get() == mid {
                            a.open_message(mid);
                        }
                    }
                    a.refresh_after_calendar();
                }
                Err(e) => a.toast(&plain_error(&e)),
            }
        });
        dialog.present(Some(&self.window));
    }

    fn refresh_after_calendar(self: &Rc<Self>) {
        self.refresh_sidebar();
        match self.stack.visible_child_name().as_deref() {
            Some("calendar") => self.show_calendar(),
            Some("home") => self.show_home(),
            _ => {}
        }
    }
}
