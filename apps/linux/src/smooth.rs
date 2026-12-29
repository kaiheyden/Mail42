//! Weiches Scrollen für die Mail-Liste.
//!
//! GTK springt beim Mausrad in festen Stufen und bei den Pfeiltasten Zeile für
//! Zeile, ohne Übergang. Das wirkt ruckelig. Hier gleitet die Liste stattdessen
//! in kurzen Animationen ans Ziel; mehrere Radraster hintereinander addieren
//! sich zu einem Ziel, statt einzeln zu springen. Touchpads liefern schon
//! weiche Werte und bleiben unverändert.

use adw::prelude::*;
use gtk::{gdk, glib};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

const WHEEL_MS: u32 = 220;
const KEY_MS: u32 = 160;

pub struct SmoothScroll {
    scroller: gtk::ScrolledWindow,
    anim: RefCell<Option<adw::TimedAnimation>>,
    target: Cell<f64>,
}

impl SmoothScroll {
    pub fn install(scroller: &gtk::ScrolledWindow) -> Rc<Self> {
        let me = Rc::new(Self { scroller: scroller.clone(), anim: RefCell::new(None), target: Cell::new(0.0) });
        // Pfeiltasten: GTK soll nicht selbst springen, wir gleiten (siehe follow_focus).
        if let Some(vp) = scroller.child().and_downcast::<gtk::Viewport>() {
            vp.set_scroll_to_focus(false);
        }
        let ctl = gtk::EventControllerScroll::new(gtk::EventControllerScrollFlags::VERTICAL);
        ctl.set_propagation_phase(gtk::PropagationPhase::Capture);
        let weak = Rc::downgrade(&me);
        ctl.connect_scroll(move |c, _dx, dy| {
            let Some(me) = weak.upgrade() else { return glib::Propagation::Proceed };
            if c.unit() != gdk::ScrollUnit::Wheel || dy == 0.0 {
                // Touchpad: schon weich, laufende Animation nur anhalten.
                me.stop();
                return glib::Propagation::Proceed;
            }
            let adj = me.scroller.vadjustment();
            // Gleiche Schrittweite wie GTK selbst, nur eben gleitend.
            let step = adj.page_size().powf(2.0 / 3.0);
            me.by(dy * step);
            glib::Propagation::Stop
        });
        scroller.add_controller(ctl);
        me
    }

    fn running(&self) -> bool {
        self.anim.borrow().as_ref().map(|a| a.state() == adw::AnimationState::Playing).unwrap_or(false)
    }

    fn stop(&self) {
        if let Some(a) = self.anim.borrow_mut().take() {
            a.pause();
        }
    }

    fn by(&self, delta: f64) {
        let base = if self.running() { self.target.get() } else { self.scroller.vadjustment().value() };
        self.to(base + delta, WHEEL_MS);
    }

    fn to(&self, target: f64, ms: u32) {
        let adj = self.scroller.vadjustment();
        let max = (adj.upper() - adj.page_size()).max(adj.lower());
        let target = target.clamp(adj.lower(), max);
        self.stop();
        let from = adj.value();
        self.target.set(target);
        if (target - from).abs() < 0.5 {
            return;
        }
        let a2 = adj.clone();
        let anim = adw::TimedAnimation::new(
            &self.scroller,
            from,
            target,
            ms,
            adw::CallbackAnimationTarget::new(move |v| a2.set_value(v)),
        );
        anim.set_easing(adw::Easing::EaseOutCubic);
        anim.play();
        *self.anim.borrow_mut() = Some(anim);
    }

    /// Hält eine Zeile sichtbar (für Pfeiltasten, Bild auf/ab, Pos1/Ende).
    pub fn follow_focus(&self, row: &gtk::Widget, list: &gtk::Widget) {
        let Some(b) = row.compute_bounds(list) else { return };
        let (y, h) = (b.y() as f64, b.height() as f64);
        let adj = self.scroller.vadjustment();
        let top = if self.running() { self.target.get() } else { adj.value() };
        let page = adj.page_size();
        if y < top {
            self.to(y, KEY_MS);
        } else if y + h > top + page {
            self.to(y + h - page, KEY_MS);
        }
    }
}
