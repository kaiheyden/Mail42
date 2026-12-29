//! Kleine Helfer: Arbeit im Hintergrund, Beschriftungen, Knöpfe, Anbieterzeichen.

use gtk::prelude::*;
use gtk::{gio, glib};
use std::f64::consts::PI;

/// Arbeit am Kern außerhalb der Oberfläche erledigen und das Ergebnis danach in der Oberfläche verwenden.
/// Der Kern spricht mit Servern und der Datenbank; das darf das Fenster nie anhalten.
pub fn bg<T: Send + 'static>(
    work: impl FnOnce() -> T + Send + 'static,
    done: impl FnOnce(T) + 'static,
) {
    glib::spawn_future_local(async move {
        if let Ok(v) = gio::spawn_blocking(work).await {
            done(v);
        }
    });
}

pub fn label(text: &str, classes: &[&str]) -> gtk::Label {
    let l = gtk::Label::new(Some(text));
    l.set_xalign(0.0);
    for c in classes {
        l.add_css_class(c);
    }
    l
}

/// Beschriftung, die bei Platzmangel mit „…“ endet.
pub fn line(text: &str, classes: &[&str]) -> gtk::Label {
    let l = label(text, classes);
    l.set_ellipsize(gtk::pango::EllipsizeMode::End);
    l.set_single_line_mode(true);
    l.set_hexpand(true);
    l
}

pub fn icon_button(icon: &str, tooltip: &str) -> gtk::Button {
    let b = gtk::Button::from_icon_name(icon);
    b.set_tooltip_text(Some(tooltip));
    b.add_css_class("flat");
    b.add_css_class("m42-icon");
    b.set_valign(gtk::Align::Center);
    b
}

pub fn text_button(text: &str, classes: &[&str]) -> gtk::Button {
    let b = gtk::Button::with_label(text);
    for c in classes {
        b.add_css_class(c);
    }
    b
}

pub fn hbox(spacing: i32) -> gtk::Box {
    gtk::Box::new(gtk::Orientation::Horizontal, spacing)
}

pub fn vbox(spacing: i32) -> gtk::Box {
    gtk::Box::new(gtk::Orientation::Vertical, spacing)
}

pub fn clear(b: &gtk::Box) {
    while let Some(c) = b.first_child() {
        b.remove(&c);
    }
}

pub fn clear_list(b: &gtk::ListBox) {
    b.remove_all();
}

/// "#RRGGBB" oder "#AARRGGBB" in Farbanteile 0..1.
pub fn rgba(hex: &str) -> (f64, f64, f64, f64) {
    let h = hex.trim_start_matches('#');
    let p = |i: usize| u8::from_str_radix(h.get(i..i + 2).unwrap_or("00"), 16).unwrap_or(0) as f64 / 255.0;
    match h.len() {
        8 => (p(2), p(4), p(6), p(0)),
        6 => (p(0), p(2), p(4), 1.0),
        _ => (0.5, 0.5, 0.5, 1.0),
    }
}

/// Anbieterzeichen ohne Kreis (Kai: Kreise sehen billig aus): Google-G, Microsoft-Quadrate,
/// Strato-S in Orange, Klug-K in Rot, sonst der Anfangsbuchstabe in der Kontofarbe.
pub fn brand_mark(brand: &str, letter: &str, color: &str, size: i32) -> gtk::DrawingArea {
    let area = gtk::DrawingArea::new();
    area.set_content_width(size);
    area.set_content_height(size);
    area.set_valign(gtk::Align::Center);
    let brand = brand.to_string();
    let letter = letter.chars().next().map(|c| c.to_uppercase().to_string()).unwrap_or_default();
    let color = color.to_string();
    area.set_draw_func(move |_, cr, w, h| {
        let w = w.min(h) as f64;
        match brand.as_str() {
            "google" => {
                let stroke = w * 0.2;
                let r = (w - stroke) / 2.0;
                let c = w / 2.0;
                let arc = |cr: &gtk::cairo::Context, col: &str, from: f64, sweep: f64| {
                    let (r0, g0, b0, a0) = rgba(col);
                    cr.set_source_rgba(r0, g0, b0, a0);
                    cr.set_line_width(stroke);
                    cr.new_path();
                    cr.arc(c, c, r, from.to_radians(), (from + sweep).to_radians());
                    let _ = cr.stroke();
                };
                arc(cr, "#4285F4", -40.0, 85.0);
                arc(cr, "#34A853", 45.0, 90.0);
                arc(cr, "#FBBC05", 135.0, 70.0);
                arc(cr, "#EA4335", 205.0, 115.0);
                let (r0, g0, b0, _) = rgba("#4285F4");
                cr.set_source_rgb(r0, g0, b0);
                cr.rectangle(c, c - stroke / 2.0, w / 2.0, stroke);
                let _ = cr.fill();
            }
            "microsoft" => {
                let g = w * 0.08;
                let q = (w - g) / 2.0;
                for (x, y, col) in [
                    (0.0, 0.0, "#F25022"),
                    (q + g, 0.0, "#7FBA00"),
                    (0.0, q + g, "#00A4EF"),
                    (q + g, q + g, "#FFB900"),
                ] {
                    let (r0, g0, b0, _) = rgba(col);
                    cr.set_source_rgb(r0, g0, b0);
                    cr.rectangle(x, y, q, q);
                    let _ = cr.fill();
                }
            }
            "mail42" => draw_mail42_mark(cr, w),
            other => {
                let (l, col) = match other {
                    "strato" => ("S".to_string(), "#FF8800".to_string()),
                    "klug" => ("K".to_string(), "#E30613".to_string()),
                    _ => (letter.clone(), if color.is_empty() { "#8F8F8A".into() } else { color.clone() }),
                };
                let (r0, g0, b0, a0) = rgba(&col);
                cr.set_source_rgba(r0, g0, b0, a0);
                cr.select_font_face("Inter", gtk::cairo::FontSlant::Normal, gtk::cairo::FontWeight::Bold);
                cr.set_font_size(w * 0.95);
                if let Ok(ext) = cr.text_extents(&l) {
                    cr.move_to(
                        (w - ext.width()) / 2.0 - ext.x_bearing(),
                        (w - ext.height()) / 2.0 - ext.y_bearing(),
                    );
                    let _ = cr.show_text(&l);
                }
            }
        }
    });
    area
}

/// Das Brief-Zeichen aus dem App-Icon: feiner oranger Ring mit Punkt, darin ein hellblauer Umschlag.
pub fn draw_mail42_mark(cr: &gtk::cairo::Context, w: f64) {
    let c = w / 2.0;
    let r = w * 0.44;
    cr.set_source_rgba(1.0, 0.54, 0.12, 0.25);
    cr.set_line_width(w * 0.11);
    cr.new_path();
    cr.arc(c, c, r, 0.0, 2.0 * PI);
    let _ = cr.stroke();
    cr.set_source_rgb(1.0, 0.69, 0.35);
    cr.set_line_width(w * 0.045);
    cr.new_path();
    cr.arc(c, c, r, 0.0, 2.0 * PI);
    let _ = cr.stroke();
    let (bw, bh, sw) = (w * 0.46, w * 0.32, w * 0.06);
    let (x, y) = (c - bw / 2.0, c - bh / 2.0);
    cr.set_source_rgb(0.345, 0.706, 1.0);
    cr.set_line_width(sw);
    cr.set_line_join(gtk::cairo::LineJoin::Round);
    cr.set_line_cap(gtk::cairo::LineCap::Round);
    cr.new_path();
    cr.rectangle(x, y, bw, bh);
    let _ = cr.stroke();
    cr.move_to(x + sw, y + sw);
    cr.line_to(c, c + bh * 0.12);
    cr.line_to(x + bw - sw, y + sw);
    let _ = cr.stroke();
    let a = (-45.0f64).to_radians();
    cr.set_source_rgb(1.0, 0.69, 0.35);
    cr.new_path();
    cr.arc(c + r * a.cos(), c + r * a.sin(), w * 0.075, 0.0, 2.0 * PI);
    let _ = cr.fill();
}

/// Kleiner runder Punkt (ungelesen, Kategorie).
pub fn dot(color: &str, size: i32) -> gtk::DrawingArea {
    let area = gtk::DrawingArea::new();
    area.set_content_width(size);
    area.set_content_height(size);
    area.set_valign(gtk::Align::Center);
    let color = color.to_string();
    area.set_draw_func(move |_, cr, w, h| {
        let (r, g, b, a) = rgba(&color);
        cr.set_source_rgba(r, g, b, a);
        let s = w.min(h) as f64;
        cr.arc(w as f64 / 2.0, h as f64 / 2.0, s / 2.0, 0.0, 2.0 * PI);
        let _ = cr.fill();
    });
    area
}

/// Etikett für Kategorien (helle Fläche, kräftige Schrift in der Kategoriefarbe).
pub fn chip(text: &str, color: &str) -> gtk::Label {
    let l = gtk::Label::new(Some(text));
    l.add_css_class("m42-chip");
    let (r, g, b, _) = rgba(color);
    let (r, g, b) = ((r * 255.0) as u8, (g * 255.0) as u8, (b * 255.0) as u8);
    let css = gtk::CssProvider::new();
    css.load_from_string(&format!(
        "label {{ color: rgb({r},{g},{b}); background: rgba({r},{g},{b},0.14); }}"
    ));
    #[allow(deprecated)]
    l.style_context()
        .add_provider(&css, gtk::STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    l.set_halign(gtk::Align::Start);
    l
}

/// Datei-Größe in einfacher Form.
pub fn bytes_label(n: u64) -> String {
    if n >= 1_048_576 {
        format!("{:.1} MB", n as f64 / 1_048_576.0)
    } else {
        format!("{} KB", (n / 1024).max(1))
    }
}

/// Fehlertext des Kerns ohne technische Vorsilben.
pub fn plain_error(e: &mail42_core::Mail42Error) -> String {
    let t = e.to_string();
    t.trim().to_string()
}
