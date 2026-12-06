//! Design-Werte von Mail42 – einmal definiert, auf allen Plattformen benutzt.
//!
//! Farben sind Text im Format `#RRGGBB` oder `#AARRGGBB` (mit Deckkraft),
//! damit jede Plattform sie ohne Umrechnungstabellen lesen kann.
//! Wer das Aussehen ändern will, ändert es hier, und Windows und Mac
//! übernehmen es beim nächsten Bauen.

use crate::settings::{AppSettings, Density, FontScale};

#[derive(Debug, Clone, uniffi::Record)]
pub struct ThemeColors {
    /// Grund der Seite: Startseite, Spalte mit der Mail-Liste.
    pub page: String,
    /// Karten und Kacheln auf dem Grund, mit feiner Haarlinie.
    pub card: String,
    /// Hintergrund des Fensters / Lesebereichs.
    pub background: String,
    /// Seitenleiste links (leicht abgesetzt, wie in Mac Mail).
    pub sidebar: String,
    /// Nachrichtenliste.
    pub list: String,
    /// Kacheln, Karten, Eingabefelder.
    pub surface: String,
    /// Kachel beim Überfahren.
    pub surface_hover: String,
    /// Kräftigere Fläche: Zähler, ausgewählte Filter, Tastenkürzel.
    pub surface_strong: String,
    /// Ruhiger Hintergrund für alles, was die KI geschrieben hat.
    pub ai_background: String,
    pub text_primary: String,
    pub text_secondary: String,
    pub text_tertiary: String,
    pub separator: String,
    /// Gefüllte Knöpfe und Schalter: die Textfarbe, wie im Leitstand.
    pub accent: String,
    /// Text auf Akzentfläche.
    pub on_accent: String,
    /// Klug-Rot. Nur für Ungelesen-Punkte, das Glühen der Wichtig-Kachel, den Senden-Knopf und Deep Thought.
    pub brand: String,
    pub on_brand: String,
    /// Dasselbe Rot, durchscheinend, für das Glühen.
    pub brand_glow: String,
    pub link: String,
    /// Ausgewählte Zeile in Liste und Seitenleiste.
    pub selection: String,
    pub hover: String,
    pub unread_dot: String,
    pub flag: String,
    pub danger: String,
    pub success: String,
    pub success_background: String,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct ThemeTypography {
    /// Leer = Systemschrift der Plattform.
    pub font_family: String,
    pub display: f64,
    pub title: f64,
    pub headline: f64,
    pub body: f64,
    pub caption: f64,
    /// Schrift im Lesebereich für Mails (etwas größer zum Lesen).
    pub reading: f64,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct ThemeMetrics {
    /// Innenabstand einer Listenzeile oben/unten.
    pub row_padding: f64,
    /// Abstand links/rechts in Listen und Leisten.
    pub gutter: f64,
    pub sidebar_width: f64,
    pub list_width: f64,
    pub corner_radius: f64,
    pub tile_radius: f64,
    pub tile_min_width: f64,
    pub tile_spacing: f64,
    /// Durchmesser des Absender-Kreises in der Liste (0 = keine Kreise).
    pub avatar_size: f64,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct Theme {
    pub dark: bool,
    pub colors: ThemeColors,
    pub typography: ThemeTypography,
    pub metrics: ThemeMetrics,
    /// Farben für Kategorien, in dieser Reihenfolge vergeben.
    pub category_palette: Vec<String>,
}

/// Der Startbildschirm („42“), auf allen Plattformen mit denselben Werten.
#[derive(Debug, Clone, uniffi::Record)]
pub struct IntroSpec {
    pub background: String,
    pub text: String,
    pub accent: String,
    /// Die große Zahl in der Mitte.
    pub answer: String,
    pub wordmark: String,
    pub tagline: String,
    pub footer: String,
    /// So lange läuft die Animation. Danach erscheint der Start-Knopf; das Intro bleibt stehen,
    /// bis jemand ihn drückt (oder Enter).
    pub duration_ms: u32,
    /// Aufschrift des Start-Knopfs.
    pub start_label: String,
    /// Kleiner Hinweis unten rechts.
    pub start_hint: String,
}

pub(crate) fn intro() -> IntroSpec {
    IntroSpec {
        background: s("#000000"),
        text: s("#F2F2EF"),
        accent: s("#FF4D6A"),
        answer: s("42"),
        wordmark: s("MAIL42"),
        tagline: s("Die Antwort auf die Frage nach Mails, dem Universum und dem ganzen Rest."),
        footer: s("DEIN POSTEINGANG IST BEREIT."),
        duration_ms: 6000,
        start_label: s("KEINE PANIK"),
        start_hint: s("Enter startet"),
    }
}

fn s(v: &str) -> String {
    v.to_string()
}

pub(crate) fn light_colors() -> ThemeColors {
    ThemeColors {
        page: s("#FAFAF9"),
        card: s("#FFFFFF"),
        background: s("#FFFFFF"),
        sidebar: s("#F1F1EE"),
        list: s("#FAFAF9"),
        surface: s("#F1F1EE"),
        surface_hover: s("#EBEBE7"),
        surface_strong: s("#E2E2DD"),
        ai_background: s("#F1F1EE"),
        text_primary: s("#1C1C1A"),
        text_secondary: s("#6E6E69"),
        text_tertiary: s("#757570"),
        separator: s("#EBEBE7"),
        accent: s("#1C1C1A"),
        on_accent: s("#FFFFFF"),
        // Eine Akzentfarbe (Kai, 2026-12-05): Orange wie Icon, Nebel und Halo für alles, was Aufmerksamkeit
        // will; Blau nur für Schalter und Links; Rot nur für Löschen und Warnungen.
        brand: s("#E86F00"),
        on_brand: s("#FFFFFF"),
        brand_glow: s("#33FF8A1F"),
        link: s("#0068D9"),
        selection: s("#E6E6E1"),
        hover: s("#EFEFEC"),
        unread_dot: s("#FF8A1F"),
        flag: s("#FF9500"),
        danger: s("#C4001F"),
        success: s("#0A7A3D"),
        success_background: s("#E6F4EC"),
    }
}

pub(crate) fn dark_colors() -> ThemeColors {
    ThemeColors {
        page: s("#000000"),
        card: s("#0D0D0D"),
        background: s("#0D0D0D"),
        sidebar: s("#1A1A19"),
        list: s("#000000"),
        surface: s("#1A1A19"),
        surface_hover: s("#222221"),
        surface_strong: s("#2E2E2C"),
        ai_background: s("#1A1A19"),
        text_primary: s("#F2F2EF"),
        text_secondary: s("#A3A39E"),
        text_tertiary: s("#8F8F8A"),
        separator: s("#262624"),
        accent: s("#F2F2EF"),
        on_accent: s("#000000"),
        brand: s("#FF9A3C"),
        on_brand: s("#000000"),
        brand_glow: s("#38FF8A1F"),
        link: s("#0A84FF"),
        selection: s("#2A2A28"),
        hover: s("#1F1F1E"),
        unread_dot: s("#FF9A3C"),
        flag: s("#FF9F0A"),
        danger: s("#FF6B81"),
        success: s("#52D48F"),
        success_background: s("#12301F"),
    }
}

pub(crate) fn category_palette() -> Vec<String> {
    [
        "#E5484D", "#F76B15", "#FFC53D", "#30A46C", "#0A6CFF", "#8E4EC6", "#D6409F", "#8D8D93",
    ]
    .iter()
    .map(|c| c.to_string())
    .collect()
}

/// Ruhige Farben für Absender-Kreise und Kontopunkte.
pub(crate) const AVATAR_COLORS: [&str; 8] = [
    "#5B8DEF", "#E07A5F", "#3DA58A", "#9B72CF", "#E2A03F", "#4AA3C7", "#D2697B", "#7C8A9E",
];

pub(crate) fn build_theme(settings: &AppSettings, dark: bool) -> Theme {
    let scale = match settings.font_scale {
        FontScale::Small => 0.92,
        FontScale::Medium => 1.0,
        FontScale::Large => 1.12,
    };
    let r = |v: f64| (v * scale * 2.0).round() / 2.0;
    let row_padding = match settings.density {
        Density::Compact => 3.0,
        Density::Medium => 7.0,
        Density::Comfortable => 11.0,
    };
    Theme {
        dark,
        colors: if dark { dark_colors() } else { light_colors() },
        typography: ThemeTypography {
            font_family: settings.font_family.clone(),
            display: r(30.0),
            title: r(22.0),
            headline: r(15.0),
            body: r(14.0),
            caption: r(12.0),
            reading: r(15.0),
        },
        metrics: ThemeMetrics {
            row_padding,
            gutter: 16.0,
            sidebar_width: 232.0,
            list_width: 384.0,
            corner_radius: 8.0,
            tile_radius: 20.0,
            tile_min_width: 300.0,
            tile_spacing: 12.0,
            // Entwurf „Klar“: keine Absender-Kreise in der Liste.
            avatar_size: 0.0,
        },
        category_palette: category_palette(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn valid(c: &str) -> bool {
        (c.len() == 7 || c.len() == 9)
            && c.starts_with('#')
            && c[1..].chars().all(|x| x.is_ascii_hexdigit())
    }

    #[test]
    fn all_colors_are_valid_hex() {
        for dark in [false, true] {
            let t = build_theme(&AppSettings::default(), dark);
            let c = t.colors;
            for v in [
                c.background,
                c.sidebar,
                c.list,
                c.surface,
                c.surface_hover,
                c.text_primary,
                c.text_secondary,
                c.text_tertiary,
                c.separator,
                c.accent,
                c.on_accent,
                c.selection,
                c.hover,
                c.unread_dot,
                c.flag,
                c.danger,
                c.success,
                c.success_background,
                c.surface_strong,
                c.ai_background,
                c.page,
                c.card,
                c.brand,
                c.on_brand,
                c.brand_glow,
                c.link,
            ] {
                assert!(valid(&v), "{v}");
            }
        }
        assert!(category_palette().iter().all(|c| valid(c)));
        assert!(AVATAR_COLORS.iter().all(|c| valid(c)));
    }
}
