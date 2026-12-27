//! Formatierleiste beim Schreiben (Kai 27.12.2026, alle Plattformen):
//! fett, kursiv, unterstrichen, dazu Schrift und Größe fest sichtbar mit dem
//! aktuellen Wert, ohne Animation. Eingefügter Text kommt immer ohne fremde
//! Schriften, Größen und Farben an (GTK fügt nur reinen Text ein).
//! Beim Senden wird daraus HTML (`Draft::body_html`); ohne Formatierung bleibt es reiner Text.

use crate::util::*;
use adw::prelude::*;
use gtk::glib;
use std::cell::Cell;
use std::rc::Rc;

/// Schriftgrößen in Punkt wie in Word (Kai 27.12.2026). Standard 11.
pub const SIZES: [(&str, u32); 12] = [("8", 8), ("9", 9), ("10", 10), ("11", 11), ("12", 12), ("14", 14), ("16", 16), ("18", 18), ("20", 20), ("24", 24), ("28", 28), ("36", 36)];
const DEFAULT_SIZE: usize = 3;
pub const FONTS: [(&str, &str, &str); 3] = [
    ("Standard", "Inter, sans-serif", "Inter, Arial, Helvetica, sans-serif"),
    ("Serifen", "serif", "Georgia, 'Times New Roman', serif"),
    ("Schreibmaschine", "monospace", "Menlo, Consolas, 'Courier New', monospace"),
];
const STYLES: [(&str, &str, &str); 3] = [("b", "Fett (Strg+B)", "<b>B</b>"), ("i", "Kursiv (Strg+I)", "<i>I</i>"), ("u", "Unterstrichen (Strg+U)", "<u>U</u>")];

pub struct Format {
    text: gtk::TextView,
    pub size: Cell<usize>,
    pub font: Cell<usize>,
    css: gtk::CssProvider,
}

impl Format {
    /// Baut die Leiste und hängt sie unter den Text.
    pub fn install(text: &gtk::TextView) -> (Rc<Self>, gtk::Widget) {
        let buf = text.buffer();
        let table = buf.tag_table();
        if table.lookup("b").is_none() {
            buf.create_tag(Some("b"), &[("weight", &700i32)]);
            buf.create_tag(Some("i"), &[("style", &gtk::pango::Style::Italic)]);
            buf.create_tag(Some("u"), &[("underline", &gtk::pango::Underline::Single)]);
        }
        let css = gtk::CssProvider::new();
        // Gilt nur für dieses eine Textfeld.
        #[allow(deprecated)]
        text.style_context().add_provider(&css, gtk::STYLE_PROVIDER_PRIORITY_USER);
        let me = Rc::new(Self { text: text.clone(), size: Cell::new(DEFAULT_SIZE), font: Cell::new(0), css });
        me.apply_look();

        let bar = hbox(4);
        bar.add_css_class("m42-format-bar");
        bar.set_margin_start(14);
        bar.set_margin_end(14);
        bar.set_margin_top(4);
        bar.set_margin_bottom(4);

        // Was beim Weiterschreiben gilt (ohne Markierung).
        let typing: Rc<[Cell<bool>; 3]> = Rc::new([Cell::new(false), Cell::new(false), Cell::new(false)]);
        let mut toggles = Vec::new();
        for (i, (tag, tip, markup)) in STYLES.iter().enumerate() {
            let b = gtk::ToggleButton::new();
            let l = gtk::Label::new(None);
            l.set_markup(markup);
            b.set_child(Some(&l));
            b.set_tooltip_text(Some(tip));
            b.add_css_class("flat");
            let t = text.clone();
            let typing = typing.clone();
            let tag = tag.to_string();
            b.connect_clicked(move |b| {
                let buf = t.buffer();
                if let Some((s, e)) = buf.selection_bounds() {
                    if b.is_active() {
                        buf.apply_tag_by_name(&tag, &s, &e);
                    } else {
                        buf.remove_tag_by_name(&tag, &s, &e);
                    }
                }
                typing[i].set(b.is_active());
                t.grab_focus();
            });
            bar.append(&b);
            toggles.push(b);
        }
        let sep = gtk::Separator::new(gtk::Orientation::Vertical);
        sep.set_margin_start(6);
        sep.set_margin_end(6);
        bar.append(&sep);

        bar.append(&label("Schrift", &["dim-label"]));
        let font = gtk::DropDown::from_strings(&FONTS.iter().map(|f| f.0).collect::<Vec<_>>());
        font.set_selected(0);
        font.set_tooltip_text(Some("Schrift der Mail"));
        bar.append(&font);
        let l = label("Größe", &["dim-label"]);
        l.set_margin_start(8);
        bar.append(&l);
        let size = gtk::DropDown::from_strings(&SIZES.iter().map(|s| s.0).collect::<Vec<_>>());
        size.set_selected(DEFAULT_SIZE as u32);
        size.set_tooltip_text(Some("Schriftgröße der Mail"));
        bar.append(&size);

        let m = me.clone();
        font.connect_selected_notify(move |d| {
            m.font.set((d.selected() as usize).min(FONTS.len() - 1));
            m.apply_look();
        });
        let m = me.clone();
        size.connect_selected_notify(move |d| {
            m.size.set((d.selected() as usize).min(SIZES.len() - 1));
            m.apply_look();
        });

        // Neu getippter Text bekommt die gerade aktiven Auszeichnungen.
        let ty = typing.clone();
        buf.connect_insert_text(move |buf, pos, txt| {
            let end = pos.offset();
            let n = txt.chars().count() as i32;
            let buf = buf.clone();
            let ty = ty.clone();
            // Erst nach dem Einfügen markieren (die Position ist dann gültig).
            glib::idle_add_local_once(move || {
                let s = buf.iter_at_offset(end);
                let e = buf.iter_at_offset(end + n);
                for (i, (tag, _, _)) in STYLES.iter().enumerate() {
                    if ty[i].get() {
                        buf.apply_tag_by_name(tag, &s, &e);
                    } else {
                        buf.remove_tag_by_name(tag, &s, &e);
                    }
                }
            });
        });
        // Knöpfe zeigen, was an der Schreibmarke gilt.
        let tg = toggles.clone();
        let ty = typing.clone();
        buf.connect_mark_set(move |buf, iter, mark| {
            if mark.name().as_deref() != Some("insert") {
                return;
            }
            let at = if iter.offset() > 0 { let mut p = *iter; p.backward_char(); p } else { *iter };
            for (i, (tag, _, _)) in STYLES.iter().enumerate() {
                let on = buf.tag_table().lookup(tag).map(|t| at.has_tag(&t)).unwrap_or(false);
                ty[i].set(on);
                if tg[i].is_active() != on {
                    // Nur Anzeige: Signal nicht auslösen.
                    tg[i].set_active(on);
                }
            }
        });
        // Strg+B / I / U
        let keys = gtk::EventControllerKey::new();
        let tg = toggles.clone();
        keys.connect_key_pressed(move |_, key, _, state| {
            if !state.contains(gtk::gdk::ModifierType::CONTROL_MASK) {
                return glib::Propagation::Proceed;
            }
            let i = match key.to_lower() {
                gtk::gdk::Key::b => 0,
                gtk::gdk::Key::i => 1,
                gtk::gdk::Key::u => 2,
                _ => return glib::Propagation::Proceed,
            };
            tg[i].emit_clicked();
            glib::Propagation::Stop
        });
        text.add_controller(keys);
        (me, bar.upcast())
    }

    fn apply_look(&self) {
        let pt = SIZES[self.size.get()].1;
        let fam = FONTS[self.font.get()].1;
        self.css.load_from_string(&format!("textview, textview text {{ font-size: {pt}pt; font-family: {fam}; }}"));
        let _ = &self.text;
    }

    /// HTML des Texts, leer wenn nichts formatiert ist (dann geht reiner Text raus).
    pub fn html(&self) -> String {
        let buf = self.text.buffer();
        let (start, end) = buf.bounds();
        let table = buf.tag_table();
        let tags: Vec<(&str, gtk::TextTag)> = STYLES.iter().filter_map(|(n, _, _)| table.lookup(n).map(|t| (*n, t))).collect();
        let mut any = false;
        let mut out = String::new();
        let mut it = start;
        while it.offset() < end.offset() {
            let mut next = it;
            if !next.forward_to_tag_toggle(None::<&gtk::TextTag>) || next.offset() > end.offset() {
                next = end;
            }
            let chunk = buf.text(&it, &next, false).to_string();
            let on: Vec<&str> = tags.iter().filter(|(_, t)| it.has_tag(t)).map(|(n, _)| *n).collect();
            if !on.is_empty() {
                any = true;
            }
            for n in &on {
                out.push_str(&format!("<{n}>"));
            }
            out.push_str(&escape(&chunk).replace('\n', "<br>\n"));
            for n in on.iter().rev() {
                out.push_str(&format!("</{n}>"));
            }
            if next.offset() == it.offset() {
                break;
            }
            it = next;
        }
        if !any && self.size.get() == DEFAULT_SIZE && self.font.get() == 0 {
            return String::new();
        }
        format!(
            "<div style=\"font-family: {}; font-size: {}pt; line-height: 1.45;\">{}</div>",
            FONTS[self.font.get()].2,
            SIZES[self.size.get()].1,
            out
        )
    }
}

fn escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}
