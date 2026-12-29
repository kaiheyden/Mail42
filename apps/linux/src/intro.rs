//! Startbild „42“ (Hommage an den Anhalter): Sterne, ein Ring zeichnet sich, ein Punkt mit Kometenschweif
//! jagt herum und läuft aus, die Ziffern rollen wie ein Zählwerk und rasten auf 42 ein. Danach erscheint der
//! Knopf „Mail42 starten“; das Startbild bleibt, bis jemand ihn drückt (oder Enter). Wie Android.

use crate::app::App;
use adw::prelude::*;
use gtk::{gdk, glib};
use std::cell::Cell;
use std::f64::consts::PI;
use std::rc::Rc;

fn phase(t: f64, begin: f64, duration: f64, ease: bool) -> f64 {
    let x = ((t - begin) / duration).clamp(0.0, 1.0);
    if ease { 1.0 - (1.0 - x).powi(3) } else { x }
}

fn ease_out_back(x: f64) -> f64 {
    let c1 = 1.1;
    let c3 = c1 + 1.0;
    let y = x - 1.0;
    1.0 + c3 * y * y * y + c1 * y * y
}

fn roll_start(col: usize) -> f64 {
    0.3 + 0.12 * col as f64
}
fn roll_end(col: usize) -> f64 {
    1.75 + 0.55 * col as f64
}

struct Seeded(u64);
impl Seeded {
    fn next(&mut self) -> f64 {
        self.0 = self.0 * 16807 % 2147483647;
        self.0 as f64 / 2147483647.0
    }
}

struct Star {
    x: f64,
    y: f64,
    r: f64,
    period: f64,
    delay: f64,
}

fn stars() -> Vec<Star> {
    let mut s = Seeded(42);
    (0..260)
        .map(|_| Star {
            x: s.next(),
            y: s.next(),
            r: if s.next() < 0.85 { 1.4 } else { 2.4 },
            period: 2.0 + s.next() * 3.0,
            delay: s.next(),
        })
        .collect()
}

impl App {
    pub fn build_intro(self: &Rc<Self>, then_account: bool) -> gtk::Widget {
        let spec = self.engine.intro();
        let playful = self.fun.get();
        let overlay = gtk::Overlay::new();
        overlay.add_css_class("m42-intro");
        let area = gtk::DrawingArea::new();
        area.set_hexpand(true);
        area.set_vexpand(true);
        let start = Rc::new(Cell::new(None::<i64>));
        let t_now = Rc::new(Cell::new(0.0f64));
        let star_list = Rc::new(stars());
        let answer = spec.answer.clone();
        let wordmark = spec.wordmark.clone();
        let tagline = spec.tagline.clone();
        {
            let t_now = t_now.clone();
            area.set_draw_func(move |_, cr, w, h| {
                let t = if playful { t_now.get() } else { 9.0 };
                draw(cr, w as f64, h as f64, t, playful, &star_list, &answer, &wordmark, &tagline);
            });
        }
        {
            let (start, t_now) = (start.clone(), t_now.clone());
            area.add_tick_callback(move |w, clock| {
                let now = clock.frame_time();
                let s = match start.get() {
                    Some(s) => s,
                    None => {
                        start.set(Some(now));
                        now
                    }
                };
                t_now.set((now - s) as f64 / 1e6);
                w.queue_draw();
                if t_now.get() > 12.0 && !playful {
                    return glib::ControlFlow::Break;
                }
                glib::ControlFlow::Continue
            });
        }
        overlay.set_child(Some(&area));

        // Start-Knopf
        let button = gtk::Button::with_label("Mail42 starten");
        button.add_css_class("m42-start-button");
        button.set_halign(gtk::Align::Center);
        button.set_valign(gtk::Align::End);
        button.set_margin_bottom(90);
        button.set_opacity(0.0);
        overlay.add_overlay(&button);
        let b2 = button.clone();
        let t2 = t_now.clone();
        let shown = Rc::new(Cell::new(false));
        let sh = shown.clone();
        button.add_tick_callback(move |_, _| {
            let t = if playful { t2.get() } else { 9.0 };
            let a = phase(t, 5.7, 0.7, false);
            b2.set_opacity(a);
            if a >= 1.0 {
                sh.set(true);
                return glib::ControlFlow::Break;
            }
            glib::ControlFlow::Continue
        });

        // Oben rechts: Seriös / Panik
        let mode = gtk::Button::with_label(if playful { "Panik · Seriös" } else { "Seriös · Panik" });
        mode.add_css_class("flat");
        mode.add_css_class("m42-mode-switch");
        mode.set_halign(gtk::Align::End);
        mode.set_valign(gtk::Align::Start);
        mode.set_margin_top(14);
        mode.set_margin_end(16);
        mode.set_tooltip_text(Some(if playful { "Auf Seriös umschalten: keine Effekte, kein Spiel" } else { "Auf Panik umschalten: Effekte und Spiel" }));
        let weak = Rc::downgrade(self);
        mode.connect_clicked(move |_| {
            if let Some(a) = weak.upgrade() {
                let now = !a.fun.get();
                a.fun.set(now);
                let _ = a.engine.set_ui_state("fun_mode".into(), if now { "1" } else { "0" }.into());
                a.show_intro(then_account);
            }
        });
        overlay.add_overlay(&mode);

        let go = {
            let weak = Rc::downgrade(self);
            let shown = shown.clone();
            let t3 = t_now.clone();
            Rc::new(move || {
                let Some(a) = weak.upgrade() else { return };
                if playful && t3.get() < 2.0 && !shown.get() {
                    return;
                }
                if then_account || a.engine.accounts().map(|x| x.is_empty()).unwrap_or(true) {
                    a.show_mail();
                    a.add_account_dialog();
                } else if a.engine.settings().start_on_home {
                    a.show_home();
                } else {
                    a.show_mail();
                }
            })
        };
        let g = go.clone();
        button.connect_clicked(move |b| {
            if playful {
                // Kurz „Keine Panik“ zeigen, dann weiter.
                b.set_label("Keine Panik");
                let g = g.clone();
                glib::timeout_add_local_once(std::time::Duration::from_millis(650), move || g());
            } else {
                g();
            }
        });
        let keys = gtk::EventControllerKey::new();
        let g = go.clone();
        keys.connect_key_pressed(move |_, key, _, _| {
            if key == gdk::Key::Return || key == gdk::Key::KP_Enter || key == gdk::Key::space {
                g();
                return glib::Propagation::Stop;
            }
            glib::Propagation::Proceed
        });
        overlay.add_controller(keys);
        overlay.set_focusable(true);
        let o = overlay.clone();
        glib::idle_add_local_once(move || {
            o.grab_focus();
        });
        overlay.upcast()
    }
}

#[allow(clippy::too_many_arguments)]
fn draw(cr: &gtk::cairo::Context, w: f64, h: f64, t: f64, playful: bool, stars: &[Star], answer: &str, wordmark: &str, tagline: &str) {
    cr.set_source_rgb(0.0, 0.0, 0.0);
    let _ = cr.paint();
    let ring_blue = (0.56, 0.706, 1.0);
    let accent = (1.0, 0.30, 0.415);

    // Sterne
    for s in stars {
        let alpha = if t < s.delay { 0.25 } else { 0.25 + 0.75 * (0.5 - 0.5 * ((t - s.delay) / s.period * 2.0 * PI).cos()) };
        cr.set_source_rgba(0.867, 0.902, 1.0, alpha);
        cr.new_path();
        cr.arc(s.x * w, s.y * h, s.r / 2.0, 0.0, 2.0 * PI);
        let _ = cr.fill();
    }

    let ring = (h * 0.42).min(360.0);
    let cx = w / 2.0;
    let cy = h * 0.38;
    let r = ring / 2.0;

    // Welle, die sich einmal ausbreitet
    let warp = phase(t, 0.0, 2.75, false);
    let warp_alpha = if t < 0.83 { 0.9 * phase(t, 0.0, 0.83, false) } else { 0.9 * (1.0 - phase(t, 0.83, 1.92, false)) };
    cr.set_line_width(1.0);
    cr.set_source_rgba(ring_blue.0, ring_blue.1, ring_blue.2, 0.35 * warp_alpha);
    cr.new_path();
    cr.arc(cx, cy, r * 1.7 * (0.2 + 1.6 * warp), 0.0, 2.0 * PI);
    let _ = cr.stroke();
    cr.set_source_rgba(ring_blue.0, ring_blue.1, ring_blue.2, 0.18);
    cr.new_path();
    cr.arc(cx, cy, r, 0.0, 2.0 * PI);
    let _ = cr.stroke();
    // Der Ring zeichnet sich
    let sweep = 2.0 * PI * phase(t, 0.25, 2.25, true);
    if sweep > 0.0 {
        cr.set_line_width(2.0);
        cr.set_line_cap(gtk::cairo::LineCap::Round);
        cr.set_source_rgba(accent.0, accent.1, accent.2, phase(t, 0.25, 1.0, false));
        cr.new_path();
        cr.arc(cx, cy, r, -PI / 2.0, -PI / 2.0 + sweep);
        let _ = cr.stroke();
    }
    // Schockwelle, wenn die 42 einrastet
    let land = roll_end(answer.len().saturating_sub(1));
    if t > land && t < land + 1.1 {
        let q = (t - land) / 1.1;
        cr.set_line_width(2.5 - 1.5 * q);
        cr.set_source_rgba(ring_blue.0, ring_blue.1, ring_blue.2, 0.5 * (1.0 - q));
        cr.new_path();
        cr.arc(cx, cy, r * (1.0 + 0.9 * q), 0.0, 2.0 * PI);
        let _ = cr.stroke();
    }

    let spin_end = 5.0;
    let gone = if playful { 1.0 - phase(t, spin_end + 0.4, 0.8, false) } else { 1.0 };
    let spin = |at: f64, begin: f64| phase(at, begin, spin_end - begin, true);

    // Zweite, geneigte Bahn mit kleinem Begleiter
    let moon_alpha = phase(t, 1.2, 1.2, false) * gone;
    if moon_alpha > 0.0 && playful {
        cr.save().ok();
        cr.translate(cx, cy);
        cr.rotate((-28.0f64).to_radians());
        let (rx, ry) = (r * 1.32, r * 0.42);
        cr.save().ok();
        cr.scale(1.0, ry / rx);
        cr.set_line_width(1.0 * rx / ry);
        cr.set_source_rgba(ring_blue.0, ring_blue.1, ring_blue.2, 0.10 * moon_alpha);
        cr.new_path();
        cr.arc(0.0, 0.0, rx, 0.0, 2.0 * PI);
        cr.restore().ok();
        let _ = cr.stroke();
        for i in 0..14 {
            let am = -1.6 * 2.0 * PI * spin(t - i as f64 * 0.02, 1.2);
            let k = 1.0 - i as f64 / 14.0;
            cr.set_source_rgba(accent.0, accent.1, accent.2, 0.55 * k * k * moon_alpha);
            cr.new_path();
            cr.arc(am.cos() * rx, am.sin() * ry, 1.2 + 1.6 * k, 0.0, 2.0 * PI);
            let _ = cr.fill();
        }
        cr.restore().ok();
    }

    // Der Punkt kreist erst schnell, mit Kometenschweif und Funken, und läuft dann aus
    let dot_alpha = phase(t, 0.5, 0.5, false) * gone;
    let angle = |at: f64| 3.5 * 2.0 * PI * spin(at, 0.5) - PI / 2.0;
    if dot_alpha > 0.0 {
        let trail = 56;
        for i in (1..=trail).rev() {
            let ai = angle(t - i as f64 * 0.006);
            let k = 1.0 - i as f64 / trail as f64;
            cr.set_source_rgba(ring_blue.0, ring_blue.1, ring_blue.2, 0.6 * k * k * dot_alpha);
            cr.new_path();
            cr.arc(cx + ai.cos() * r, cy + ai.sin() * r, 1.0 + 4.5 * k, 0.0, 2.0 * PI);
            let _ = cr.fill();
        }
        if t > 0.6 && playful {
            let every = 0.05;
            let last = (t / every) as i64;
            for n in (0.max(last - 18)..=last).rev() {
                let born = n as f64 * every;
                if born < 0.6 {
                    break;
                }
                let life = (t - born) / 0.9;
                if !(0.0..=1.0).contains(&life) {
                    continue;
                }
                let born_speed = 1.0 - ((born - 0.5) / (spin_end - 0.5)).clamp(0.0, 1.0);
                if born_speed <= 0.05 {
                    continue;
                }
                let jitter = ((n * 7919) % 100) as f64 / 100.0;
                let ab = angle(born) + (jitter - 0.5) * 0.12;
                let out = r + (6.0 + 26.0 * jitter) * life;
                cr.set_source_rgba(1.0, 1.0, 1.0, 0.7 * (1.0 - life) * dot_alpha * born_speed);
                cr.new_path();
                cr.arc(cx + ab.cos() * out, cy + ab.sin() * out, 0.6 + 1.2 * (1.0 - life), 0.0, 2.0 * PI);
                let _ = cr.fill();
            }
        }
        let a = angle(t);
        let (dx, dy) = (cx + a.cos() * r, cy + a.sin() * r);
        let fade_k = if playful { phase(t, spin_end + 0.4, 0.8, false) } else { 0.0 };
        let glow_r = 30.0 + 26.0 * fade_k * (1.0 - fade_k) * 4.0;
        let g = gtk::cairo::RadialGradient::new(dx, dy, 0.0, dx, dy, glow_r);
        g.add_color_stop_rgba(0.0, ring_blue.0, ring_blue.1, ring_blue.2, 0.85 * dot_alpha);
        g.add_color_stop_rgba(0.4, ring_blue.0, ring_blue.1, ring_blue.2, 0.25 * dot_alpha);
        g.add_color_stop_rgba(1.0, 0.0, 0.0, 0.0, 0.0);
        let _ = cr.set_source(&g);
        cr.new_path();
        cr.arc(dx, dy, glow_r, 0.0, 2.0 * PI);
        let _ = cr.fill();
        cr.set_source_rgba(1.0, 1.0, 1.0, dot_alpha);
        cr.new_path();
        cr.arc(dx, dy, 5.5 * (1.0 - 0.6 * fade_k), 0.0, 2.0 * PI);
        let _ = cr.fill();
    }

    // Die 42 als Zählwerk
    let size = ring * 0.46;
    cr.select_font_face("Inter", gtk::cairo::FontSlant::Normal, gtk::cairo::FontWeight::Bold);
    cr.set_font_size(size * 1.25);
    let cell_w = cr.text_extents("0").map(|e| e.x_advance()).unwrap_or(size) * 1.02;
    let cell_h = size * 1.25;
    let total_w = cell_w * answer.len() as f64;
    let base_y = cy + size * 0.45;
    let appear = phase(t, 0.3, 0.5, false);
    let bump = if t < land { 0.0 } else { 1.0 - phase(t, land, 0.45, false) };
    let scale = (0.86 + 0.14 * phase(t, 0.3, 0.7, true)) * (1.0 + 0.07 * bump * bump);
    cr.save().ok();
    cr.translate(cx, cy);
    cr.scale(scale, scale);
    cr.translate(-cx, -cy);
    cr.rectangle(cx - total_w, cy - cell_h * 0.62, total_w * 2.0, cell_h * 1.05);
    cr.clip();
    for (col, ch) in answer.chars().enumerate() {
        let target = ch.to_digit(10).unwrap_or(0) as f64;
        let rounds = 3.0 + 2.0 * col as f64;
        let total = rounds * 10.0 + target;
        let (x0, x1) = (roll_start(col), roll_end(col));
        let x = ((t - x0) / (x1 - x0)).clamp(0.0, 1.0);
        let pos = total * ease_out_back(x);
        let k = pos.floor() as i64;
        let frac = pos - k as f64;
        let left = cx - total_w / 2.0 + col as f64 * cell_w;
        for j in -1..=1i64 {
            let d = (k + j).rem_euclid(10);
            let txt = d.to_string();
            let y = base_y + (j as f64 - frac) * cell_h;
            let near = (1.0 - (y - base_y).abs() / (cell_h * 0.85)).clamp(0.0, 1.0);
            if near <= 0.0 {
                continue;
            }
            let gw = cr.text_extents(&txt).map(|e| e.x_advance()).unwrap_or(cell_w);
            cr.set_source_rgba(0.95, 0.95, 0.94, near * appear);
            cr.move_to(left + (cell_w - gw) / 2.0, y);
            let _ = cr.show_text(&txt);
        }
        if t > x1 && t < x1 + 0.6 {
            let q = 1.0 - (t - x1) / 0.6;
            let txt = (target as i64).to_string();
            let gw = cr.text_extents(&txt).map(|e| e.x_advance()).unwrap_or(cell_w);
            cr.set_source_rgba(ring_blue.0, ring_blue.1, ring_blue.2, 0.55 * q);
            cr.move_to(left + (cell_w - gw) / 2.0, base_y);
            let _ = cr.show_text(&txt);
        }
    }
    cr.restore().ok();

    // Schriftzug und Satz
    let below = cy + r;
    let wa = phase(t, 2.0, 1.0, false);
    cr.select_font_face("Inter", gtk::cairo::FontSlant::Normal, gtk::cairo::FontWeight::Normal);
    cr.set_font_size(24.0);
    let spaced: String = wordmark.chars().map(|c| c.to_string()).collect::<Vec<_>>().join(" ");
    if let Ok(e) = cr.text_extents(&spaced) {
        cr.set_source_rgba(0.95, 0.95, 0.94, wa);
        cr.move_to(cx - e.x_advance() / 2.0, below + 56.0 + 10.0 * (1.0 - phase(t, 2.0, 1.0, true)));
        let _ = cr.show_text(&spaced);
    }
    let ta = phase(t, 2.38, 1.0, false);
    cr.set_font_size(16.0);
    if let Ok(e) = cr.text_extents(tagline) {
        cr.set_source_rgba(0.788, 0.827, 0.949, ta);
        cr.move_to(cx - e.x_advance() / 2.0, below + 92.0 + 10.0 * (1.0 - phase(t, 2.38, 1.0, true)));
        let _ = cr.show_text(tagline);
    }
    // Balken, der dem Start-Knopf Platz macht
    let bar_a = phase(t, 2.38, 0.62, false) * (1.0 - phase(t, 5.6, 0.3, false));
    if bar_a > 0.0 {
        let by = h - 112.0;
        cr.set_source_rgba(ring_blue.0, ring_blue.1, ring_blue.2, 0.18 * bar_a);
        cr.rectangle(cx - 100.0, by, 200.0, 2.0);
        let _ = cr.fill();
        cr.set_source_rgba(accent.0, accent.1, accent.2, bar_a);
        cr.rectangle(cx - 100.0, by, 200.0 * phase(t, 2.5, 3.1, false), 2.0);
        let _ = cr.fill();
    }
}
