//! Mail-Ansicht: schwarzer Streifen, schwarze Seitenleiste, Liste und Lesebereich nebeneinander
//! (wie die Android-App auf dem Tablet).

use crate::app::{App, Filter};
use crate::util::*;
use adw::prelude::*;
use gtk::{gdk, glib};
use mail42_core::{MessageRow, SidebarIcon, SidebarItem};
use std::rc::Rc;

/// Abschnitte ohne eigene Überschrift (Datum steht rechts in der Zeile, wie im Leitstand).
const NO_HEADER: [&str; 5] = ["Angeheftet", "Heute", "Gestern", "Diese Woche", "Früher"];

impl App {
    pub fn build_mail(self: &Rc<Self>) {
        let root = vbox(0);
        root.add_css_class("m42-root");

        // ---------- Schwarzer Streifen
        let strip = hbox(6);
        strip.add_css_class("m42-strip");
        let toggle = icon_button("sidebar-show-symbolic", "Seitenleiste ein/aus");
        strip.append(&toggle);
        let mark_box = hbox(0);
        mark_box.set_margin_start(6);
        let account_btn = gtk::Button::new();
        account_btn.add_css_class("flat");
        let ab = hbox(12);
        ab.append(&mark_box);
        let strip_label = label("ALLE KONTEN", &["m42-account-label"]);
        ab.append(&strip_label);
        account_btn.set_child(Some(&ab));
        account_btn.set_tooltip_text(Some("Konto wählen"));
        strip.append(&account_btn);
        let status = label("", &["m42-account-label"]);
        status.set_opacity(0.6);
        status.set_margin_start(16);
        status.set_visible(false);
        status.set_hexpand(true);
        status.set_xalign(0.0);
        strip.append(&status);
        let spacer = gtk::Box::new(gtk::Orientation::Horizontal, 0);
        spacer.set_hexpand(true);
        strip.append(&spacer);
        let bt = icon_button("starred-symbolic", "Deep Thought");
        bt.add_css_class("m42-bt-spark");
        let refresh = icon_button("view-refresh-symbolic", "Mails abholen (F5)");
        let cal = icon_button("x-office-calendar-symbolic", "Kalender");
        let home = icon_button("go-home-symbolic", "Startseite");
        strip.append(&bt);
        strip.append(&refresh);
        strip.append(&cal);
        strip.append(&home);
        root.append(&strip);

        // ---------- Seitenleiste + Inhalt
        let body = hbox(0);
        body.set_vexpand(true);
        let sidebar = vbox(0);
        sidebar.add_css_class("m42-sidebar");
        let side_scroll = gtk::ScrolledWindow::new();
        side_scroll.set_hscrollbar_policy(gtk::PolicyType::Never);
        side_scroll.set_child(Some(&sidebar));
        side_scroll.set_size_request(270, -1);
        side_scroll.add_css_class("m42-sidebar");
        side_scroll.set_hexpand(false);
        let revealer = gtk::Revealer::new();
        revealer.set_transition_type(gtk::RevealerTransitionType::SlideRight);
        revealer.set_child(Some(&side_scroll));
        revealer.set_hexpand(false);
        let open = self.engine.ui_state("tablet_sidebar".into()) != "0";
        revealer.set_reveal_child(open);
        body.append(&revealer);

        // Liste
        let list_panel = vbox(0);
        list_panel.add_css_class("m42-panel");
        list_panel.set_margin_end(4);
        let head = hbox(8);
        head.set_margin_start(22);
        head.set_margin_end(12);
        head.set_margin_top(12);
        let list_title = line("Eingang", &["m42-list-title"]);
        head.append(&list_title);
        let sort = gtk::MenuButton::new();
        sort.set_icon_name("view-sort-descending-symbolic");
        sort.set_tooltip_text(Some("Sortieren und filtern"));
        sort.add_css_class("flat");
        sort.set_popover(Some(&self.sort_popover()));
        head.append(&sort);
        let search_btn = icon_button("system-search-symbolic", "Suchen (Strg+F)");
        search_btn.add_css_class("m42-link");
        head.append(&search_btn);
        list_panel.append(&head);

        let search_entry = gtk::SearchEntry::new();
        search_entry.set_placeholder_text(Some("In allen Mails suchen"));
        search_entry.add_css_class("m42-search");
        search_entry.set_margin_start(18);
        search_entry.set_margin_end(18);
        search_entry.set_margin_top(6);
        let search_bar = gtk::Revealer::new();
        search_bar.set_child(Some(&search_entry));
        list_panel.append(&search_bar);

        let tabs = hbox(0);
        tabs.set_margin_start(22);
        tabs.set_margin_top(8);
        tabs.set_margin_bottom(4);
        list_panel.append(&tabs);

        // Leise Zeile der Anhang-Ablage, nur wenn sie etwas braucht (wie Android).
        let filing_hint = gtk::Revealer::new();
        let hint_btn = gtk::Button::new();
        hint_btn.add_css_class("flat");
        hint_btn.add_css_class("m42-filing-hint");
        let hint_row = hbox(8);
        hint_row.append(&gtk::Image::from_icon_name("folder-remote-symbolic"));
        let filing_hint_label = line("", &[]);
        filing_hint_label.set_hexpand(true);
        hint_row.append(&filing_hint_label);
        hint_row.append(&label("Ansehen", &["m42-link"]));
        hint_btn.set_child(Some(&hint_row));
        hint_btn.set_margin_start(12);
        hint_btn.set_margin_end(12);
        filing_hint.set_child(Some(&hint_btn));
        list_panel.append(&filing_hint);
        let weak = Rc::downgrade(self);
        hint_btn.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.open_filing();
            }
        });

        let list = gtk::ListBox::new();
        list.add_css_class("m42-list");
        list.set_selection_mode(gtk::SelectionMode::Multiple);
        // Einfacher Klick wählt (und öffnet) die Mail; Strg/Umschalt wählen mehrere.
        // Mit Aktivieren per Einfachklick wählt GTK im Mehrfachmodus gar nichts.
        list.set_activate_on_single_click(false);
        let list_scroller = gtk::ScrolledWindow::new();
        list_scroller.set_hscrollbar_policy(gtk::PolicyType::Never);
        list_scroller.set_vexpand(true);
        list_scroller.set_child(Some(&list));
        list_panel.append(&list_scroller);
        let smooth = crate::smooth::SmoothScroll::install(&list_scroller);

        // Lesebereich
        let reader = vbox(0);
        reader.add_css_class("m42-reader-panel");
        reader.set_margin_start(4);

        let paned = gtk::Paned::new(gtk::Orientation::Horizontal);
        paned.set_start_child(Some(&list_panel));
        paned.set_end_child(Some(&reader));
        paned.set_resize_start_child(false);
        paned.set_shrink_start_child(false);
        paned.set_shrink_end_child(false);
        paned.set_wide_handle(false);
        let width = self.engine.ui_state("tablet_list_width".into()).parse::<i32>().unwrap_or(430);
        paned.set_position(width.clamp(320, 900));
        paned.set_hexpand(true);
        body.append(&paned);
        root.append(&body);

        self.stack.add_named(&root, Some("mail"));

        *self.mail.borrow_mut() = Some(crate::app::MailUi {
            sidebar_revealer: revealer.clone(),
            sidebar,
            strip_mark: mark_box,
            strip_label,
            list: list.clone(),
            list_scroller: list_scroller.clone(),
            list_title,
            tabs,
            search_bar: search_bar.clone(),
            search_entry: search_entry.clone(),
            reader,
            status,
            filing_hint: filing_hint.clone(),
            filing_hint_label: filing_hint_label.clone(),
        });

        // ---------- Verhalten
        let weak = Rc::downgrade(self);
        toggle.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                let ui = a.mail.borrow();
                let ui = ui.as_ref().unwrap();
                let on = !ui.sidebar_revealer.reveals_child();
                ui.sidebar_revealer.set_reveal_child(on);
                let _ = a.engine.set_ui_state("tablet_sidebar".into(), if on { "1" } else { "0" }.into());
            }
        });
        let weak = Rc::downgrade(self);
        account_btn.connect_clicked(move |b| {
            if let Some(a) = weak.upgrade() {
                a.account_popover(b);
            }
        });
        let weak = Rc::downgrade(self);
        bt.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.show_big_thought();
            }
        });
        let weak = Rc::downgrade(self);
        refresh.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.sync_now();
            }
        });
        let weak = Rc::downgrade(self);
        cal.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.show_calendar();
            }
        });
        let weak = Rc::downgrade(self);
        home.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.show_home();
            }
        });
        let weak = Rc::downgrade(self);
        search_btn.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                let open = {
                    let ui = a.mail.borrow();
                    !ui.as_ref().unwrap().search_bar.reveals_child()
                };
                if open {
                    a.open_search();
                } else {
                    a.close_search();
                }
            }
        });
        let weak = Rc::downgrade(self);
        search_entry.connect_search_changed(move |e| {
            if let Some(a) = weak.upgrade() {
                *a.search.borrow_mut() = e.text().to_string();
                a.reload_list();
                // Kurz danach auch auf dem Server suchen (ältere Mails, die nur als Kopf da sind).
                let text = e.text().to_string();
                if text.trim().len() >= 3 {
                    let a2 = a.clone();
                    glib::timeout_add_local_once(std::time::Duration::from_millis(1200), move || {
                        if *a2.search.borrow() != text {
                            return;
                        }
                        let engine = a2.engine.clone();
                        let a3 = a2.clone();
                        bg(move || engine.search_server(text), move |r| {
                            if matches!(r, Ok(n) if n > 0) {
                                a3.reload_list();
                            }
                        });
                    });
                }
            }
        });
        let weak = Rc::downgrade(self);
        search_entry.connect_stop_search(move |_| {
            if let Some(a) = weak.upgrade() {
                a.close_search();
            }
        });
        let weak = Rc::downgrade(self);
        list.connect_selected_rows_changed(move |l| {
            let Some(a) = weak.upgrade() else { return };
            let ids: Vec<i64> = l
                .selected_rows()
                .iter()
                .filter_map(|r| r.widget_name().parse::<i64>().ok())
                .collect();
            *a.picked.borrow_mut() = ids.clone();
            match ids.len() {
                0 => {}
                1 => {
                    // Beim schnellen Durchblättern mit den Pfeiltasten nicht jede
                    // Mail einzeln laden (das bremst die Liste), sondern erst die,
                    // auf der man kurz stehen bleibt. Ein einzelner Klick öffnet sofort.
                    let id = ids[0];
                    let now = std::time::Instant::now();
                    let quick = a.last_pick.get().map(|t| now - t < std::time::Duration::from_millis(350)).unwrap_or(false);
                    a.last_pick.set(Some(now));
                    let gen = a.pick_gen.get() + 1;
                    a.pick_gen.set(gen);
                    if !quick {
                        if a.open_id.get() != id {
                            a.open_message(id);
                        }
                    } else {
                        let a2 = a.clone();
                        glib::timeout_add_local_once(std::time::Duration::from_millis(170), move || {
                            if a2.pick_gen.get() == gen && *a2.picked.borrow() == [id] && a2.open_id.get() != id {
                                a2.open_message(id);
                            }
                        });
                    }
                }
                _ => a.show_selection(),
            }
        });
        let weak = Rc::downgrade(self);
        list.connect_row_activated(move |_, row| {
            if row.widget_name() == "more" {
                if let Some(a) = weak.upgrade() {
                    a.limit.set((a.limit.get() * 3).min(5000));
                    a.reload_list();
                }
            }
        });
        // Rechtsklick auf eine Mail: Aktionen.
        let click = gtk::GestureClick::new();
        click.set_button(3);
        let weak = Rc::downgrade(self);
        click.connect_pressed(move |g, _, x, y| {
            let Some(a) = weak.upgrade() else { return };
            let Some(list) = g.widget().and_downcast::<gtk::ListBox>() else { return };
            let Some(row) = list.row_at_y(y as i32) else { return };
            let Ok(id) = row.widget_name().parse::<i64>() else { return };
            if !row.is_selected() {
                list.unselect_all();
                list.select_row(Some(&row));
            }
            a.row_menu(&list, id, x, y);
        });
        list.add_controller(click);
        // Pfeiltasten: Liste gleitet mit, statt zu springen.
        let l2 = list.clone();
        let sm = smooth.clone();
        self.window.connect_focus_widget_notify(move |w| {
            let Some(f) = gtk::prelude::GtkWindowExt::focus(w) else { return };
            if let Some(row) = f.downcast_ref::<gtk::ListBoxRow>() {
                if row.parent().as_ref() == Some(l2.upcast_ref()) {
                    sm.follow_focus(row.upcast_ref(), l2.upcast_ref());
                }
            }
        });
        let weak = Rc::downgrade(self);
        paned.connect_position_notify(move |p| {
            if let Some(a) = weak.upgrade() {
                let _ = a.engine.set_ui_state("tablet_list_width".into(), p.position().to_string());
            }
        });
        // Entf löscht die gewählten Mails.
        let keys = gtk::EventControllerKey::new();
        let weak = Rc::downgrade(self);
        keys.connect_key_pressed(move |_, key, _, _| {
            let Some(a) = weak.upgrade() else { return glib::Propagation::Proceed };
            if key == gdk::Key::Delete {
                let ids = a.picked.borrow().clone();
                if !ids.is_empty() {
                    a.delete_messages(ids);
                    return glib::Propagation::Stop;
                }
            }
            glib::Propagation::Proceed
        });
        list.add_controller(keys);

        self.show_reader_empty();
    }

    pub fn open_search(self: &Rc<Self>) {
        if let Some(ui) = self.mail.borrow().as_ref() {
            ui.search_bar.set_reveal_child(true);
            ui.search_entry.grab_focus();
        }
    }

    pub fn close_search(self: &Rc<Self>) {
        let had = !self.search.borrow().is_empty();
        if let Some(ui) = self.mail.borrow().as_ref() {
            ui.search_bar.set_reveal_child(false);
            ui.search_entry.set_text("");
        }
        self.search.borrow_mut().clear();
        if had {
            self.reload_list();
        }
    }

    /// Einen Ordner (oder Ort wie „Markiert“) zeigen.
    pub fn open_mailbox(self: &Rc<Self>, key: &str) {
        if self.stack.visible_child_name().as_deref() != Some("mail") {
            self.stack.set_visible_child_name("mail");
        }
        if key == "calendar" {
            self.show_calendar();
            return;
        }
        *self.mailbox.borrow_mut() = key.to_string();
        // Kai: der Posteingang öffnet immer im Reiter „Fokus“.
        self.filter.set(Filter::Focus);
        self.limit.set(300);
        self.open_id.set(0);
        self.show_reader_empty();
        self.refresh_sidebar();
        self.reload_list();
    }

    // ------------------------------------------------------------ Seitenleiste

    pub fn refresh_sidebar(self: &Rc<Self>) {
        let engine = self.engine.clone();
        let a = self.clone();
        bg(
            move || {
                let accounts = engine.accounts().unwrap_or_default();
                let brands: Vec<String> = accounts.iter().map(|x| engine.account_brand(x.id).unwrap_or_default()).collect();
                let favorites = engine.sidebar_favorites().unwrap_or_default();
                let sections = engine.sidebar().unwrap_or_default();
                let outbox = engine.outbox();
                let agenda = engine.calendar_agenda(7).unwrap_or_default();
                (accounts, brands, favorites, sections, outbox, agenda)
            },
            move |(accounts, brands, favorites, sections, outbox, agenda)| {
                a.fill_sidebar(accounts, brands, favorites, sections, outbox, agenda);
            },
        );
    }

    #[allow(clippy::too_many_arguments)]
    fn fill_sidebar(
        self: &Rc<Self>,
        accounts: Vec<mail42_core::Account>,
        brands: Vec<String>,
        favorites: Vec<SidebarItem>,
        sections: Vec<mail42_core::SidebarSection>,
        outbox: Vec<mail42_core::OutboxEntry>,
        agenda: Vec<mail42_core::AgendaDay>,
    ) {
        let ui = self.mail.borrow();
        let Some(ui) = ui.as_ref() else { return };
        let side = &ui.sidebar;
        clear(side);
        let current = self.mailbox.borrow().clone();

        // Streifen oben: Zeichen und Name des Kontos.
        clear(&ui.strip_mark);
        let shown = current
            .strip_prefix("account:")
            .and_then(|id| id.parse::<i64>().ok())
            .or_else(|| {
                let fid = current.strip_prefix("folder:")?;
                sections.iter().find(|s| s.account_id > 0 && s.items.iter().any(|i| i.key == format!("folder:{fid}"))).map(|s| s.account_id)
            });
        match shown.and_then(|id| accounts.iter().position(|x| x.id == id)) {
            Some(i) => {
                ui.strip_mark.append(&brand_mark(&brands[i], &accounts[i].label, &accounts[i].color, 20));
                ui.strip_label.set_label(&spaced(&accounts[i].label));
            }
            None if accounts.len() == 1 => {
                ui.strip_mark.append(&brand_mark(&brands[0], &accounts[0].label, &accounts[0].color, 20));
                ui.strip_label.set_label(&spaced(&accounts[0].label));
            }
            None => {
                ui.strip_mark.append(&brand_mark("mail42", "", "", 22));
                ui.strip_label.set_label("ALLE KONTEN");
            }
        }

        let new_mail = gtk::Button::new();
        let nb = hbox(10);
        nb.append(&gtk::Image::from_icon_name("document-edit-symbolic"));
        nb.append(&label("Neue Mail", &[]));
        new_mail.set_child(Some(&nb));
        new_mail.add_css_class("m42-new-mail");
        let weak = Rc::downgrade(self);
        new_mail.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.compose_new();
            }
        });
        side.append(&new_mail);

        let all_unread: u32 = accounts.iter().map(|x| x.unread).sum();
        side.append(&self.side_row("all-inboxes", "Alle Eingänge", all_unread, None, 0, &current));
        for f in &favorites {
            side.append(&self.side_row(&f.key, &f.title, f.unread, None, 0, &current));
        }
        if !outbox.is_empty() {
            let failed = outbox.iter().any(|o| !o.error.is_empty());
            side.append(&self.side_row(
                "outbox",
                if failed { "Postausgang ⚠" } else { "Postausgang" },
                outbox.len() as u32,
                None,
                0,
                &current,
            ));
        }

        // Konten (einklappbar), je Konto eine Zeile; „···“ öffnet die Ordner.
        let closed = self.engine.ui_state("sidebar_accounts_closed".into()) == "1";
        let head = gtk::Button::new();
        head.add_css_class("flat");
        let hb = hbox(6);
        hb.append(&label("KONTEN", &["m42-side-heading"]));
        let arrow = gtk::Image::from_icon_name(if closed { "pan-end-symbolic" } else { "pan-down-symbolic" });
        arrow.set_margin_top(12);
        arrow.set_opacity(0.6);
        hb.append(&arrow);
        head.set_child(Some(&hb));
        head.set_halign(gtk::Align::Start);
        let weak = Rc::downgrade(self);
        head.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                let now = a.engine.ui_state("sidebar_accounts_closed".into()) == "1";
                let _ = a.engine.set_ui_state("sidebar_accounts_closed".into(), if now { "0" } else { "1" }.into());
                a.refresh_sidebar();
            }
        });
        side.append(&head);
        if !closed {
            let open_accounts = self.engine.ui_state("linux_open_accounts".into());
            for (i, acc) in accounts.iter().enumerate() {
                let section = sections.iter().find(|s| s.account_id == acc.id);
                let inbox = section
                    .and_then(|s| s.items.iter().find(|it| matches!(it.icon, SidebarIcon::Inbox)))
                    .map(|it| it.key.clone())
                    .unwrap_or_else(|| format!("account:{}", acc.id));
                let mark = brand_mark(&brands[i], &acc.label, &acc.color, 18);
                let row = self.side_row(&inbox, &acc.label, acc.unread, Some(mark.upcast()), 0, &current);
                let expanded = open_accounts.split(',').any(|x| x == acc.id.to_string());
                let more = icon_button(if expanded { "pan-down-symbolic" } else { "view-more-horizontal-symbolic" }, "Ordner");
                more.set_opacity(0.7);
                let id = acc.id;
                let weak = Rc::downgrade(self);
                more.connect_clicked(move |_| {
                    if let Some(a) = weak.upgrade() {
                        let raw = a.engine.ui_state("linux_open_accounts".into());
                        let mut ids: Vec<String> = raw.split(',').filter(|x| !x.is_empty()).map(str::to_string).collect();
                        let key = id.to_string();
                        if ids.contains(&key) {
                            ids.retain(|x| *x != key);
                        } else {
                            ids.push(key);
                        }
                        let _ = a.engine.set_ui_state("linux_open_accounts".into(), ids.join(","));
                        a.refresh_sidebar();
                    }
                });
                if let Some(b) = row.child().and_downcast::<gtk::Box>() {
                    b.append(&more);
                }
                side.append(&row);
                if expanded {
                    if let Some(s) = section {
                        for it in &s.items {
                            if matches!(it.icon, SidebarIcon::Inbox) {
                                continue;
                            }
                            let fav = favorites.iter().any(|f| f.key == it.key);
                            let row = self.side_row(&it.key, &it.title, it.unread, None, it.depth + 1, &current);
                            let star = icon_button(if fav { "starred-symbolic" } else { "non-starred-symbolic" }, "Als Favorit oben zeigen");
                            star.set_opacity(if fav { 0.9 } else { 0.35 });
                            let key = it.key.clone();
                            let weak = Rc::downgrade(self);
                            star.connect_clicked(move |_| {
                                if let Some(a) = weak.upgrade() {
                                    let _ = a.engine.set_sidebar_favorite(key.clone(), !fav);
                                    a.refresh_sidebar();
                                }
                            });
                            if let Some(b) = row.child().and_downcast::<gtk::Box>() {
                                b.append(&star);
                            }
                            side.append(&row);
                        }
                    }
                }
            }
        }

        // „Mehr …“: Markiert, Wartet auf Antwort, Anhänge, Kontakte, Kategorien.
        let more_open = self.engine.ui_state("linux_more_open".into()) == "1";
        let more = gtk::Button::new();
        more.add_css_class("flat");
        let mb = hbox(6);
        mb.append(&label("Mehr …", &["m42-side-title"]));
        let sp = gtk::Box::new(gtk::Orientation::Horizontal, 0);
        sp.set_hexpand(true);
        mb.append(&sp);
        mb.append(&gtk::Image::from_icon_name(if more_open { "pan-down-symbolic" } else { "pan-end-symbolic" }));
        more.set_child(Some(&mb));
        more.set_margin_start(8);
        more.set_margin_end(8);
        let weak = Rc::downgrade(self);
        more.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                let now = a.engine.ui_state("linux_more_open".into()) == "1";
                let _ = a.engine.set_ui_state("linux_more_open".into(), if now { "0" } else { "1" }.into());
                a.refresh_sidebar();
            }
        });
        side.append(&more);
        if more_open {
            if let Some(first) = sections.first() {
                for it in &first.items {
                    if matches!(it.icon, SidebarIcon::Home | SidebarIcon::Inbox | SidebarIcon::Calendar)
                        || favorites.iter().any(|f| f.key == it.key)
                    {
                        continue;
                    }
                    side.append(&self.side_row(&it.key, &it.title, it.unread, None, 1, &current));
                }
            }
            for s in sections.iter().filter(|s| s.account_id == 0 && !s.title.is_empty()) {
                for it in &s.items {
                    let d = dot(if it.color.is_empty() { "#8F8F8A" } else { &it.color }, 9);
                    side.append(&self.side_row(&it.key, &it.title, it.unread, Some(d.upcast()), 1, &current));
                }
            }
        }

        // Termine: die nächsten Tage als dunkle Karten.
        let sep = gtk::Separator::new(gtk::Orientation::Horizontal);
        sep.set_margin_top(10);
        sep.set_margin_start(18);
        sep.set_margin_end(18);
        sep.set_opacity(0.3);
        side.append(&sep);
        let th = hbox(0);
        th.append(&label("TERMINE", &["m42-side-heading"]));
        let sp = gtk::Box::new(gtk::Orientation::Horizontal, 0);
        sp.set_hexpand(true);
        th.append(&sp);
        let cal = text_button("Kalender ›", &["flat", "m42-side-link"]);
        cal.set_margin_top(8);
        cal.set_margin_end(8);
        let weak = Rc::downgrade(self);
        cal.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.show_calendar();
            }
        });
        th.append(&cal);
        side.append(&th);
        let mut shown_days = 0;
        for day in agenda.iter().filter(|d| !d.events.is_empty()).take(4) {
            shown_days += 1;
            let today = day.title.starts_with("Heute");
            let dl = label(&day.title, &["m42-event-day"]);
            if today {
                dl.add_css_class("today");
            }
            side.append(&dl);
            for ev in day.events.iter().take(4) {
                let card = vbox(1);
                card.add_css_class("m42-event-card");
                if !ev.color.is_empty() {
                    let css = gtk::CssProvider::new();
                    css.load_from_string(&format!("box {{ border-left-color: {}; }}", ev.color));
                    #[allow(deprecated)]
                    card.style_context().add_provider(&css, gtk::STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
                }
                card.append(&label(if ev.all_day { "Ganztägig" } else { &ev.time_label }, &["m42-event-time"]));
                card.append(&line(&ev.title, &["m42-event-title"]));
                if !ev.location.is_empty() {
                    card.append(&line(&ev.location, &["m42-event-time"]));
                }
                let click = gtk::GestureClick::new();
                let weak = Rc::downgrade(self);
                let (eid, start) = (ev.id, ev.start);
                click.connect_released(move |_, _, _, _| {
                    if let Some(a) = weak.upgrade() {
                        a.edit_event_dialog(eid, start);
                    }
                });
                card.add_controller(click);
                side.append(&card);
            }
        }
        if shown_days == 0 {
            let l = label("Keine Termine in den nächsten 7 Tagen", &["m42-event-time"]);
            l.set_margin_start(18);
            l.set_margin_top(4);
            side.append(&l);
        }

        let spacer = gtk::Box::new(gtk::Orientation::Vertical, 0);
        spacer.set_vexpand(true);
        side.append(&spacer);
        let foot = hbox(8);
        foot.set_margin_start(10);
        foot.set_margin_bottom(10);
        foot.set_margin_top(14);
        let add = text_button("+ Konto", &["flat", "m42-side-link"]);
        let weak = Rc::downgrade(self);
        add.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.add_account_dialog();
            }
        });
        let settings = text_button("Einstellungen", &["flat", "m42-side-link"]);
        let weak = Rc::downgrade(self);
        settings.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                a.open_settings();
            }
        });
        foot.append(&add);
        foot.append(&settings);
        side.append(&foot);
    }

    fn side_row(
        self: &Rc<Self>,
        key: &str,
        title: &str,
        count: u32,
        mark: Option<gtk::Widget>,
        depth: u32,
        current: &str,
    ) -> gtk::Button {
        let b = gtk::Button::new();
        b.add_css_class("flat");
        b.add_css_class("m42-side-row");
        if key == current {
            b.add_css_class("active");
        }
        let row = hbox(10);
        row.set_margin_start(4 + (depth as i32) * 14);
        if let Some(m) = mark {
            row.append(&m);
        }
        let t = line(title, &["m42-side-title"]);
        row.append(&t);
        if count > 0 {
            let c = label(&count.to_string(), &["m42-side-count"]);
            if key.starts_with("smart:") || key == "outbox" || key == "flagged" {
                c.add_css_class("quiet");
            }
            row.append(&c);
        }
        b.set_child(Some(&row));
        let key = key.to_string();
        let weak = Rc::downgrade(self);
        b.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                match key.as_str() {
                    "outbox" => a.show_outbox(),
                    "calendar" => a.show_calendar(),
                    "contacts" => a.show_contacts(),
                    "attachments" => a.show_attachments(),
                    k => a.open_mailbox(k),
                }
            }
        });
        b
    }

    fn account_popover(self: &Rc<Self>, anchor: &gtk::Button) {
        let pop = gtk::Popover::new();
        pop.set_parent(anchor);
        let bx = vbox(2);
        bx.set_margin_top(8);
        bx.set_margin_bottom(8);
        bx.set_margin_start(6);
        bx.set_margin_end(6);
        bx.append(&label("KONTO WÄHLEN", &["m42-side-heading"]));
        let accounts = self.engine.accounts().unwrap_or_default();
        let sections = self.engine.sidebar().unwrap_or_default();
        let mut entries: Vec<(String, String, String, String, u32)> = Vec::new();
        if accounts.len() > 1 {
            entries.push(("all-inboxes".into(), "Alle Konten".into(), "mail42".into(), String::new(), accounts.iter().map(|a| a.unread).sum()));
        }
        for acc in &accounts {
            let inbox = sections
                .iter()
                .find(|s| s.account_id == acc.id)
                .and_then(|s| s.items.iter().find(|it| matches!(it.icon, SidebarIcon::Inbox)))
                .map(|it| it.key.clone())
                .unwrap_or_else(|| format!("account:{}", acc.id));
            entries.push((inbox, acc.label.clone(), self.engine.account_brand(acc.id).unwrap_or_default(), acc.email.clone(), acc.unread));
        }
        for (key, title, brand, email, unread) in entries {
            let b = gtk::Button::new();
            b.add_css_class("flat");
            let row = hbox(12);
            row.set_margin_top(4);
            row.set_margin_bottom(4);
            row.append(&brand_mark(&brand, &title, "#8F8F8A", 24));
            let col = vbox(0);
            col.append(&label(&title, &["heading"]));
            if !email.is_empty() {
                col.append(&label(&email, &["dim-label", "caption"]));
            }
            col.set_hexpand(true);
            row.append(&col);
            if unread > 0 {
                row.append(&label(&unread.to_string(), &["dim-label"]));
            }
            b.set_child(Some(&row));
            let weak = Rc::downgrade(self);
            let p = pop.clone();
            b.connect_clicked(move |_| {
                p.popdown();
                if let Some(a) = weak.upgrade() {
                    a.open_mailbox(&key);
                }
            });
            bx.append(&b);
        }
        let add = text_button("+ Konto hinzufügen", &["flat"]);
        let weak = Rc::downgrade(self);
        let p = pop.clone();
        add.connect_clicked(move |_| {
            p.popdown();
            if let Some(a) = weak.upgrade() {
                a.add_account_dialog();
            }
        });
        bx.append(&add);
        pop.set_child(Some(&bx));
        pop.connect_closed(|p| p.unparent());
        pop.popup();
    }

    // ------------------------------------------------------------ Liste

    pub fn reload_list(self: &Rc<Self>) {
        let engine = self.engine.clone();
        let key = self.mailbox.borrow().clone();
        let search = self.search.borrow().clone();
        let search = (!search.trim().is_empty()).then_some(search);
        let limit = self.limit.get();
        let a = self.clone();
        bg(
            move || {
                let rows = engine.messages_first(key.clone(), search.clone(), limit);
                let counts = engine.list_counts(key.clone(), search).ok();
                let title = engine.mailbox_title(key);
                (rows, counts, title)
            },
            move |(rows, counts, title)| {
                match rows {
                    Ok(r) => *a.rows.borrow_mut() = r,
                    Err(e) => a.toast(&plain_error(&e)),
                }
                *a.counts.borrow_mut() = counts;
                a.render_list(&title);
            },
        );
    }

    fn other_count(&self) -> usize {
        self.rows.borrow().iter().filter(|r| r.bulk && !r.pinned).count()
    }

    fn render_list(self: &Rc<Self>, title: &str) {
        let ui = self.mail.borrow();
        let Some(ui) = ui.as_ref() else { return };
        let rows = self.rows.borrow();
        let unread = rows.iter().filter(|r| r.unread).count();
        ui.list_title.set_label(&if unread > 0 { format!("{title} · {unread} ungelesen") } else { title.to_string() });

        // Reiter: Fokus / Sonstige (N), dazu ein aktiver Filter mit ×.
        let other_total = match self.counts.borrow().as_ref() {
            Some(c) if rows.len() as u32 >= self.limit.get() => c.bulk as usize,
            _ => self.other_count(),
        };
        let searching = !self.search.borrow().trim().is_empty();
        let mut filter = self.filter.get();
        if searching {
            filter = Filter::Everything;
        } else if filter == Filter::Other && other_total == 0 {
            filter = Filter::Focus;
        }
        clear(&ui.tabs);
        let tab = |f: Filter, text: String, closable: bool| {
            let b = gtk::Button::with_label(&text);
            b.add_css_class("m42-tab");
            if filter == f {
                b.add_css_class("active");
            }
            let weak = Rc::downgrade(self);
            b.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    a.filter.set(if closable { Filter::Focus } else { f });
                    a.render_list(&a.list_title_text());
                }
            });
            b
        };
        if searching {
            ui.tabs.append(&tab(Filter::Everything, "Suchergebnisse".into(), false));
        } else if other_total > 0 {
            ui.tabs.append(&tab(Filter::Focus, "Fokus".into(), false));
            ui.tabs.append(&tab(Filter::Other, format!("Sonstige ({other_total})"), false));
        } else if !matches!(filter, Filter::Unread | Filter::Flagged | Filter::Attachments) {
            ui.tabs.append(&tab(Filter::Focus, "Alle".into(), false));
        }
        if matches!(filter, Filter::Unread | Filter::Flagged | Filter::Attachments | Filter::Everything) && !searching {
            ui.tabs.append(&tab(filter, format!("{} ×", filter.title()), true));
        }

        let others = self.other_count();
        let visible: Vec<&MessageRow> = rows
            .iter()
            .filter(|r| match filter {
                Filter::Focus => others == 0 || !r.bulk || r.pinned,
                Filter::Other => r.bulk && !r.pinned,
                Filter::Everything => true,
                Filter::Unread => r.unread,
                Filter::Flagged => r.flagged || r.pinned,
                Filter::Attachments => r.has_attachments,
            })
            .collect();
        let tabs = matches!(filter, Filter::Focus | Filter::Other);

        let keep: Vec<i64> = self.picked.borrow().clone();
        let vadj = ui.list_scroller.vadjustment().value();
        clear_list(&ui.list);
        if visible.is_empty() {
            let row = gtk::ListBoxRow::new();
            row.set_selectable(false);
            row.set_activatable(false);
            row.add_css_class("m42-section-row");
            let l = label(
                if searching { "Nichts gefunden." } else if self.engine.accounts().map(|a| a.is_empty()).unwrap_or(true) { "Noch kein Konto. Unten links „+ Konto“." } else { "Hier ist gerade nichts." },
                &["m42-empty"],
            );
            l.set_margin_top(40);
            l.set_halign(gtk::Align::Center);
            row.set_child(Some(&l));
            ui.list.append(&row);
        }
        let mut last_section = String::new();
        for r in visible {
            let section = if r.pinned { "Angeheftet".to_string() } else if tabs { r.section.clone() } else { String::new() };
            if section != last_section && !section.is_empty() && !NO_HEADER.contains(&section.as_str()) {
                let row = gtk::ListBoxRow::new();
                row.set_selectable(false);
                row.set_activatable(false);
                row.add_css_class("m42-section-row");
                row.set_child(Some(&label(&section.to_uppercase(), &["m42-section"])));
                ui.list.append(&row);
            }
            last_section = section;
            let row = self.message_row(r);
            ui.list.append(&row);
            if keep.contains(&r.id) {
                ui.list.select_row(Some(&row));
            }
        }
        if rows.len() as u32 >= self.limit.get() && self.limit.get() < 5000 {
            let row = gtk::ListBoxRow::new();
            row.set_widget_name("more");
            row.set_selectable(false);
            row.set_activatable(false);
            row.add_css_class("m42-section-row");
            let b = text_button("Ältere Mails laden …", &["flat", "m42-more"]);
            b.set_halign(gtk::Align::Center);
            b.set_margin_top(10);
            b.set_margin_bottom(10);
            let weak = Rc::downgrade(self);
            b.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    a.limit.set((a.limit.get() * 3).min(5000));
                    a.reload_list();
                }
            });
            row.set_child(Some(&b));
            ui.list.append(&row);
        }
        let adj = ui.list_scroller.vadjustment();
        glib::idle_add_local_once(move || adj.set_value(vadj));
    }

    /// Zeichnet eine Zeile neu (z. B. nach dem Lesen: Punkt und Fett weg),
    /// ohne die ganze Liste neu aufzubauen.
    pub(crate) fn refresh_row(self: &Rc<Self>, id: i64) {
        let Some(r) = self.rows.borrow().iter().find(|r| r.id == id).cloned() else { return };
        let ui = self.mail.borrow();
        let Some(ui) = ui.as_ref() else { return };
        let name = id.to_string();
        let mut child = ui.list.first_child();
        while let Some(w) = child {
            if w.widget_name() == name {
                if let Some(row) = w.downcast_ref::<gtk::ListBoxRow>() {
                    let fresh = self.message_row(&r);
                    let inner = fresh.child();
                    fresh.set_child(None::<&gtk::Widget>);
                    row.set_child(inner.as_ref());
                }
                break;
            }
            child = w.next_sibling();
        }
    }

    fn list_title_text(&self) -> String {
        self.engine.mailbox_title(self.mailbox.borrow().clone())
    }

    pub(crate) fn message_row(self: &Rc<Self>, r: &MessageRow) -> gtk::ListBoxRow {
        let row = gtk::ListBoxRow::new();
        row.set_widget_name(&r.id.to_string());
        let outer = hbox(0);
        outer.add_css_class("m42-row");
        // Linker Rand: oranger Punkt für ungelesen.
        let margin = gtk::Box::new(gtk::Orientation::Vertical, 0);
        margin.set_size_request(18, -1);
        if r.unread {
            let d = dot("#FF8A1F", 8);
            d.set_valign(gtk::Align::Start);
            d.set_margin_top(7);
            d.set_halign(gtk::Align::Center);
            margin.append(&d);
        }
        outer.append(&margin);
        let col = vbox(2);
        col.set_hexpand(true);
        let top = hbox(6);
        let sender = line(&r.sender, &["m42-sender"]);
        if r.unread {
            sender.add_css_class("unread");
        }
        top.append(&sender);
        if r.flagged {
            top.append(&label("⚑", &["m42-flag"]));
        }
        if r.pinned {
            let i = gtk::Image::from_icon_name("view-pin-symbolic");
            i.add_css_class("m42-flag");
            i.set_pixel_size(14);
            top.append(&i);
        }
        if r.has_attachments {
            let i = gtk::Image::from_icon_name("mail-attachment-symbolic");
            i.set_pixel_size(14);
            i.set_opacity(0.6);
            top.append(&i);
        }
        if r.answered {
            let i = gtk::Image::from_icon_name("mail-replied-symbolic");
            i.set_pixel_size(14);
            i.set_opacity(0.5);
            top.append(&i);
        }
        let date = label(&r.date_label, &["m42-date"]);
        date.set_hexpand(false);
        top.append(&date);
        col.append(&top);
        let subject = line(if r.subject.is_empty() { "(ohne Betreff)" } else { &r.subject }, &["m42-subject"]);
        if r.unread {
            subject.add_css_class("unread");
        }
        col.append(&subject);
        if !r.preview.is_empty() {
            col.append(&line(&r.preview, &["m42-preview"]));
        }
        if !r.categories.is_empty() || !r.handler.is_empty() {
            let chips = hbox(6);
            for c in &r.categories {
                chips.append(&chip(&c.name, &c.color));
            }
            if !r.handler.is_empty() {
                chips.append(&chip(&format!("in Bearbeitung von {}", r.handler), "#0068D9"));
            }
            col.append(&chips);
        }
        outer.append(&col);
        row.set_child(Some(&outer));
        // Doppelklick öffnet die Mail in einem eigenen Fenster? Nein: wie Android im Lesebereich.
        row
    }

    fn sort_popover(self: &Rc<Self>) -> gtk::Popover {
        let pop = gtk::Popover::new();
        let bx = vbox(2);
        bx.set_margin_top(8);
        bx.set_margin_bottom(8);
        bx.set_margin_start(6);
        bx.set_margin_end(6);
        bx.append(&label("ZEIGEN", &["m42-side-heading"]));
        for f in [Filter::Focus, Filter::Everything, Filter::Unread, Filter::Flagged, Filter::Attachments] {
            let b = text_button(if f == Filter::Focus { "Fokus (Standard)" } else { f.title() }, &["flat"]);
            b.child().and_downcast::<gtk::Label>().map(|l| l.set_xalign(0.0));
            let weak = Rc::downgrade(self);
            let p = pop.clone();
            b.connect_clicked(move |_| {
                p.popdown();
                if let Some(a) = weak.upgrade() {
                    a.filter.set(f);
                    a.render_list(&a.list_title_text());
                }
            });
            bx.append(&b);
        }
        let mark_all = text_button("Alle als gelesen markieren", &["flat"]);
        mark_all.child().and_downcast::<gtk::Label>().map(|l| l.set_xalign(0.0));
        let weak = Rc::downgrade(self);
        let p = pop.clone();
        mark_all.connect_clicked(move |_| {
            p.popdown();
            if let Some(a) = weak.upgrade() {
                let ids: Vec<i64> = a.rows.borrow().iter().filter(|r| r.unread).map(|r| r.id).collect();
                let engine = a.engine.clone();
                let a2 = a.clone();
                bg(move || { let _ = engine.set_read_many(ids, true); engine.push_changes() }, move |_| a2.after_change());
            }
        });
        bx.append(&gtk::Separator::new(gtk::Orientation::Horizontal));
        bx.append(&mark_all);
        pop.set_child(Some(&bx));
        pop
    }

    /// Rechtsklick-Menü einer Mail (wirkt auf alle gewählten Mails).
    fn row_menu(self: &Rc<Self>, list: &gtk::ListBox, id: i64, x: f64, y: f64) {
        let ids = {
            let p = self.picked.borrow();
            if p.contains(&id) { p.clone() } else { vec![id] }
        };
        let row = self.rows.borrow().iter().find(|r| r.id == id).cloned();
        let Some(row) = row else { return };
        let pop = gtk::Popover::new();
        pop.set_parent(list);
        pop.set_pointing_to(Some(&gdk::Rectangle::new(x as i32, y as i32, 1, 1)));
        pop.set_has_arrow(false);
        let bx = vbox(0);
        bx.set_margin_top(6);
        bx.set_margin_bottom(6);
        let entries: Vec<(&str, Box<dyn Fn(&Rc<App>, Vec<i64>)>)> = vec![
            (if row.unread { "Als gelesen markieren" } else { "Als ungelesen markieren" }, {
                let unread = row.unread;
                Box::new(move |a: &Rc<App>, ids: Vec<i64>| a.set_read(ids, unread))
            }),
            (if row.flagged { "Markierung entfernen" } else { "Markieren" }, {
                let f = row.flagged;
                Box::new(move |a: &Rc<App>, ids: Vec<i64>| a.set_flag(ids, !f))
            }),
            (if row.pinned { "Lösen" } else { "Anheften" }, {
                let p = row.pinned;
                Box::new(move |a: &Rc<App>, ids: Vec<i64>| a.set_pin(ids, !p))
            }),
            ("Verschieben …", Box::new(|a: &Rc<App>, ids: Vec<i64>| a.move_dialog(ids))),
            ("Archivieren", Box::new(|a: &Rc<App>, ids: Vec<i64>| a.archive_messages(ids))),
            ("Löschen", Box::new(|a: &Rc<App>, ids: Vec<i64>| a.delete_messages(ids))),
        ];
        for (title, act) in entries {
            let b = text_button(title, &["flat"]);
            b.child().and_downcast::<gtk::Label>().map(|l| l.set_xalign(0.0));
            let weak = Rc::downgrade(self);
            let p = pop.clone();
            let ids = ids.clone();
            b.connect_clicked(move |_| {
                p.popdown();
                if let Some(a) = weak.upgrade() {
                    act(&a, ids.clone());
                }
            });
            bx.append(&b);
        }
        pop.set_child(Some(&bx));
        pop.connect_closed(|p| p.unparent());
        pop.popup();
    }

    // ------------------------------------------------------------ Aktionen

    pub fn set_read(self: &Rc<Self>, ids: Vec<i64>, read: bool) {
        let engine = self.engine.clone();
        let a = self.clone();
        bg(move || { let r = engine.set_read_many(ids, read); engine.push_changes(); r }, move |r| {
            if let Err(e) = r {
                a.toast(&plain_error(&e));
            }
            a.after_change();
        });
    }

    pub fn set_flag(self: &Rc<Self>, ids: Vec<i64>, on: bool) {
        let engine = self.engine.clone();
        let a = self.clone();
        bg(move || { let r = engine.set_flagged_many(ids, on); engine.push_changes(); r }, move |r| {
            if let Err(e) = r {
                a.toast(&plain_error(&e));
            }
            a.after_change();
        });
    }

    pub fn set_pin(self: &Rc<Self>, ids: Vec<i64>, on: bool) {
        let engine = self.engine.clone();
        let a = self.clone();
        bg(move || { let r = engine.set_pinned(ids, on); engine.push_changes(); r }, move |r| {
            if let Err(e) = r {
                a.toast(&plain_error(&e));
            }
            a.after_change();
        });
    }

    pub fn delete_messages(self: &Rc<Self>, ids: Vec<i64>) {
        let engine = self.engine.clone();
        self.moved(ids, move |ids| engine.delete_messages(ids));
    }

    pub fn archive_messages(self: &Rc<Self>, ids: Vec<i64>) {
        let engine = self.engine.clone();
        self.moved(ids, move |ids| engine.archive_messages(ids));
    }

    pub fn move_to(self: &Rc<Self>, ids: Vec<i64>, folder: String) {
        let engine = self.engine.clone();
        self.moved(ids, move |ids| engine.move_messages(ids, folder));
    }

    /// Löschen, Archivieren, Verschieben: sofort aus der Liste, mit „Rückgängig“.
    fn moved(
        self: &Rc<Self>,
        ids: Vec<i64>,
        work: impl FnOnce(Vec<i64>) -> Result<mail42_core::MoveOutcome, mail42_core::Mail42Error> + Send + 'static,
    ) {
        // Nächste Mail öffnen, wenn die offene verschwindet.
        let next = if ids.contains(&self.open_id.get()) {
            let rows = self.rows.borrow();
            let pos = rows.iter().position(|r| r.id == self.open_id.get());
            pos.and_then(|p| rows.iter().skip(p + 1).find(|r| !ids.contains(&r.id)).map(|r| r.id))
        } else {
            None
        };
        self.rows.borrow_mut().retain(|r| !ids.contains(&r.id));
        self.picked.borrow_mut().clear();
        let title = self.list_title_text();
        self.render_list(&title);
        if ids.contains(&self.open_id.get()) {
            self.open_id.set(0);
            match next {
                Some(n) => self.open_message(n),
                None => self.show_reader_empty(),
            }
        }
        let engine = self.engine.clone();
        let a = self.clone();
        bg(move || {
            let r = work(ids);
            let _ = engine.push_changes();
            r
        }, move |r| match r {
            Ok(out) => {
                let undo_ids = out.ids.clone();
                let a2 = a.clone();
                a.toast_undo(&out.message, out.undo_seconds.max(5), move || {
                    let engine = a2.engine.clone();
                    let ids = undo_ids.clone();
                    let a3 = a2.clone();
                    bg(move || { let r = engine.undo_move(ids); engine.push_changes(); r }, move |_| a3.after_change());
                });
                a.after_change();
            }
            Err(e) => {
                a.toast(&plain_error(&e));
                a.after_change();
            }
        });
    }

    pub fn move_dialog(self: &Rc<Self>, ids: Vec<i64>) {
        let Some(first) = ids.first().copied() else { return };
        let targets = self.engine.move_targets(first).unwrap_or_default();
        let dialog = adw::Dialog::new();
        dialog.set_title("Verschieben nach");
        dialog.set_content_width(420);
        dialog.set_content_height(560);
        let tv = adw::ToolbarView::new();
        tv.add_top_bar(&adw::HeaderBar::new());
        let bx = vbox(8);
        bx.set_margin_start(12);
        bx.set_margin_end(12);
        bx.set_margin_bottom(12);
        let search = gtk::SearchEntry::new();
        search.set_placeholder_text(Some("Ordner suchen"));
        bx.append(&search);
        let list = gtk::ListBox::new();
        list.add_css_class("boxed-list");
        for t in &targets {
            let row = adw::ActionRow::new();
            row.set_title(&glib::markup_escape_text(&t.title));
            row.set_activatable(true);
            row.set_widget_name(&t.key);
            row.set_margin_start((t.depth as i32) * 12);
            list.append(&row);
        }
        let s2 = search.clone();
        list.set_filter_func(move |row| {
            let q = s2.text().to_lowercase();
            q.is_empty()
                || row.downcast_ref::<adw::ActionRow>().map(|r| r.title().to_lowercase().contains(&q)).unwrap_or(true)
        });
        let l2 = list.clone();
        search.connect_search_changed(move |_| l2.invalidate_filter());
        let sc = gtk::ScrolledWindow::new();
        sc.set_vexpand(true);
        sc.set_child(Some(&list));
        bx.append(&sc);
        tv.set_content(Some(&bx));
        dialog.set_child(Some(&tv));
        let weak = Rc::downgrade(self);
        let d = dialog.clone();
        list.connect_row_activated(move |_, row| {
            d.close();
            if let Some(a) = weak.upgrade() {
                a.move_to(ids.clone(), row.widget_name().to_string());
            }
        });
        dialog.present(Some(&self.window));
    }

    /// Mehrere Mails gewählt: im Lesebereich die Aktionen für alle.
    fn show_selection(self: &Rc<Self>) {
        let n = self.picked.borrow().len();
        let ui = self.mail.borrow();
        let Some(ui) = ui.as_ref() else { return };
        self.open_id.set(0);
        clear(&ui.reader);
        let bx = vbox(14);
        bx.set_valign(gtk::Align::Center);
        bx.set_halign(gtk::Align::Center);
        bx.set_vexpand(true);
        bx.append(&label(&format!("{n} markiert"), &["title-1"]));
        if n == 42 {
            bx.append(&label("Die Antwort auf alles.", &["dim-label"]));
        }
        let row = hbox(8);
        let actions: Vec<(&str, Box<dyn Fn(&Rc<App>, Vec<i64>)>)> = vec![
            ("Gelesen", Box::new(|a: &Rc<App>, ids: Vec<i64>| a.set_read(ids, true))),
            ("Ungelesen", Box::new(|a: &Rc<App>, ids: Vec<i64>| a.set_read(ids, false))),
            ("Markieren", Box::new(|a: &Rc<App>, ids: Vec<i64>| a.set_flag(ids, true))),
            ("Verschieben …", Box::new(|a: &Rc<App>, ids: Vec<i64>| a.move_dialog(ids))),
            ("Archivieren", Box::new(|a: &Rc<App>, ids: Vec<i64>| a.archive_messages(ids))),
            ("Löschen", Box::new(|a: &Rc<App>, ids: Vec<i64>| a.delete_messages(ids))),
        ];
        for (t, act) in actions {
            let b = text_button(t, &["m42-pill"]);
            if t == "Löschen" {
                b.add_css_class("m42-danger");
            }
            let weak = Rc::downgrade(self);
            b.connect_clicked(move |_| {
                if let Some(a) = weak.upgrade() {
                    let ids = a.picked.borrow().clone();
                    act(&a, ids);
                }
            });
            row.append(&b);
        }
        bx.append(&row);
        ui.reader.append(&bx);
    }

    // ------------------------------------------------------------ Postausgang, Kontakte, Anhänge

    pub fn show_outbox(self: &Rc<Self>) {
        let entries = self.engine.outbox();
        let dialog = adw::Dialog::new();
        dialog.set_title("Postausgang");
        dialog.set_content_width(560);
        dialog.set_content_height(480);
        let tv = adw::ToolbarView::new();
        tv.add_top_bar(&adw::HeaderBar::new());
        let page = adw::PreferencesPage::new();
        let group = adw::PreferencesGroup::new();
        if entries.is_empty() {
            group.set_description(Some("Nichts im Postausgang."));
        }
        for e in entries {
            let row = adw::ActionRow::new();
            row.set_title(&glib::markup_escape_text(if e.subject.is_empty() { "(ohne Betreff)" } else { &e.subject }));
            let sub = if e.error.is_empty() { format!("an {} · {}", e.to, e.due_label) } else { format!("an {} · Fehler: {}", e.to, e.error) };
            row.set_subtitle(&glib::markup_escape_text(&sub));
            let now = gtk::Button::with_label("Jetzt senden");
            now.set_valign(gtk::Align::Center);
            let id = e.id;
            let weak = Rc::downgrade(self);
            let d = dialog.clone();
            now.connect_clicked(move |_| {
                d.close();
                if let Some(a) = weak.upgrade() {
                    let engine = a.engine.clone();
                    let a2 = a.clone();
                    bg(move || engine.send_outbox_now(id), move |r| {
                        a2.toast(&match r { Ok(()) => "Gesendet.".into(), Err(e) => plain_error(&e) });
                        a2.after_change();
                    });
                }
            });
            let edit = gtk::Button::with_label("Bearbeiten");
            edit.set_valign(gtk::Align::Center);
            let weak = Rc::downgrade(self);
            let d = dialog.clone();
            edit.connect_clicked(move |_| {
                d.close();
                if let Some(a) = weak.upgrade() {
                    match a.engine.cancel_outbox(id) {
                        Ok(draft) => a.compose(draft),
                        Err(e) => a.toast(&plain_error(&e)),
                    }
                    a.after_change();
                }
            });
            row.add_suffix(&edit);
            row.add_suffix(&now);
            group.add(&row);
        }
        page.add(&group);
        tv.set_content(Some(&page));
        dialog.set_child(Some(&tv));
        dialog.present(Some(&self.window));
    }

    pub fn show_contacts(self: &Rc<Self>) {
        let dialog = adw::Dialog::new();
        dialog.set_title("Kontakte");
        dialog.set_content_width(560);
        dialog.set_content_height(640);
        let tv = adw::ToolbarView::new();
        tv.add_top_bar(&adw::HeaderBar::new());
        let bx = vbox(8);
        bx.set_margin_start(12);
        bx.set_margin_end(12);
        let search = gtk::SearchEntry::new();
        search.set_placeholder_text(Some("Kontakt suchen"));
        bx.append(&search);
        let list = gtk::ListBox::new();
        list.add_css_class("boxed-list");
        let sc = gtk::ScrolledWindow::new();
        sc.set_vexpand(true);
        sc.set_child(Some(&list));
        bx.append(&sc);
        tv.set_content(Some(&bx));
        dialog.set_child(Some(&tv));
        let fill = {
            let engine = self.engine.clone();
            let list = list.clone();
            let weak = Rc::downgrade(self);
            let d = dialog.clone();
            move |q: String| {
                list.remove_all();
                let found = engine.contacts((!q.is_empty()).then_some(q)).unwrap_or_default();
                for c in found.into_iter().take(300) {
                    let row = adw::ActionRow::new();
                    row.set_title(&glib::markup_escape_text(&c.name));
                    let mut sub = c.emails.join(", ");
                    if !c.phones.is_empty() {
                        sub = format!("{sub}  {}", c.phones.join(", "));
                    }
                    row.set_subtitle(&glib::markup_escape_text(&sub));
                    if let Some(mail) = c.emails.first().cloned() {
                        let b = gtk::Button::from_icon_name("mail-send-symbolic");
                        b.set_tooltip_text(Some("Mail schreiben"));
                        b.add_css_class("flat");
                        b.set_valign(gtk::Align::Center);
                        let weak = weak.clone();
                        let d = d.clone();
                        b.connect_clicked(move |_| {
                            d.close();
                            if let Some(a) = weak.upgrade() {
                                a.compose_to(&mail);
                            }
                        });
                        row.add_suffix(&b);
                    }
                    list.append(&row);
                }
            }
        };
        fill(String::new());
        search.connect_search_changed(move |s| fill(s.text().to_string()));
        dialog.present(Some(&self.window));
    }

    pub fn show_attachments(self: &Rc<Self>) {
        let dialog = adw::Dialog::new();
        dialog.set_title("Anhänge");
        dialog.set_content_width(620);
        dialog.set_content_height(640);
        let tv = adw::ToolbarView::new();
        tv.add_top_bar(&adw::HeaderBar::new());
        let bx = vbox(8);
        bx.set_margin_start(12);
        bx.set_margin_end(12);
        let search = gtk::SearchEntry::new();
        search.set_placeholder_text(Some("Anhang suchen"));
        bx.append(&search);
        let list = gtk::ListBox::new();
        list.add_css_class("boxed-list");
        let sc = gtk::ScrolledWindow::new();
        sc.set_vexpand(true);
        sc.set_child(Some(&list));
        bx.append(&sc);
        tv.set_content(Some(&bx));
        dialog.set_child(Some(&tv));
        let fill = {
            let engine = self.engine.clone();
            let list = list.clone();
            let weak = Rc::downgrade(self);
            let d = dialog.clone();
            move |q: String| {
                list.remove_all();
                let found = if q.trim().is_empty() { engine.attachment_overview(None) } else { engine.find_attachments(q) };
                for e in found.unwrap_or_default().into_iter().take(300) {
                    let row = adw::ActionRow::new();
                    row.set_title(&glib::markup_escape_text(&e.name));
                    row.set_subtitle(&glib::markup_escape_text(&format!("{} · {} · {}", e.sender, e.date_label, e.size_label)));
                    row.set_activatable(true);
                    let weak = weak.clone();
                    let d = d.clone();
                    let (mid, idx) = (e.message_id, e.index);
                    row.connect_activated(move |_| {
                        d.close();
                        if let Some(a) = weak.upgrade() {
                            a.open_attachment(mid, idx);
                        }
                    });
                    list.append(&row);
                }
            }
        };
        fill(String::new());
        search.connect_search_changed(move |s| fill(s.text().to_string()));
        dialog.present(Some(&self.window));
    }
}

/// „Klug“ → „K L U G“ wie im Streifen der Android-App (Großbuchstaben mit Abstand).
fn spaced(text: &str) -> String {
    text.to_uppercase()
}
