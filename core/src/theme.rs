//! Design-Werte von Mail42 – einmal definiert, auf allen Plattformen benutzt.
//!
//! Farben sind Text im Format `#RRGGBB` oder `#AARRGGBB` (mit Deckkraft),
//! damit jede Plattform sie ohne Umrechnungstabellen lesen kann.
//! Wer das Aussehen ändern will, ändert es hier, und Windows und Mac
//! übernehmen es beim nächsten Bauen.

use crate::settings::{AppSettings, Density, FontScale};

#[derive(Debug, Clone, uniffi::Record)]
pub struct ThemeColors {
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
    /// Die eine Akzentfarbe.
    pub accent: String,
    /// Text auf Akzentfläche.
    pub on_accent: String,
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
    /// So lange läuft das Intro höchstens, bevor die App erscheint.
    pub duration_ms: u32,
}

pub(crate) fn intro() -> IntroSpec {
    IntroSpec {
        background: s("#070A14"),
        text: s("#EEF2FF"),
        accent: s("#5B8CFF"),
        answer: s("42"),
        wordmark: s("MAIL42"),
        tagline: s("Die Antwort auf die Frage nach Mails, dem Universum und dem ganzen Rest."),
        footer: s("KEINE PANIK. DEIN POSTEINGANG IST GLEICH DA."),
        duration_ms: 1600,
    }
}

fn s(v: &str) -> String {
    v.to_string()
}

pub(crate) fn light_colors() -> ThemeColors {
    ThemeColors {
        background: s("#FFFFFF"),
        sidebar: s("#F4F4F6"),
        list: s("#FFFFFF"),
        surface: s("#F0F0F3"),
        surface_hover: s("#E9E9ED"),
        surface_strong: s("#E4E4E9"),
        ai_background: s("#F3F6FD"),
        text_primary: s("#1D1D1F"),
        text_secondary: s("#68686D"),
        text_tertiary: s("#76767B"),
        separator: s("#E6E6EB"),
        accent: s("#0A6CFF"),
        on_accent: s("#FFFFFF"),
        selection: s("#E3EDFF"),
        hover: s("#EFEFF2"),
        unread_dot: s("#0A6CFF"),
        flag: s("#FF9500"),
        danger: s("#D93A3F"),
        success: s("#1F7A4D"),
        success_background: s("#E6F4EC"),
    }
}

pub(crate) fn dark_colors() -> ThemeColors {
    ThemeColors {
        background: s("#1C1C1E"),
        sidebar: s("#232326"),
        list: s("#1C1C1E"),
        surface: s("#2C2C2F"),
        surface_hover: s("#333337"),
        surface_strong: s("#3A3A3E"),
        ai_background: s("#22283A"),
        text_primary: s("#F2F2F4"),
        text_secondary: s("#A3A3A9"),
        text_tertiary: s("#8E8E94"),
        separator: s("#333337"),
        accent: s("#3D8BFF"),
        on_accent: s("#FFFFFF"),
        selection: s("#1F3A66"),
        hover: s("#2A2A2D"),
        unread_dot: s("#3D8BFF"),
        flag: s("#FF9F0A"),
        danger: s("#E5484D"),
        success: s("#6FD39C"),
        success_background: s("#183A2A"),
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
    let compact = settings.density == Density::Compact;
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
            row_padding: if compact { 6.0 } else { 11.0 },
            gutter: 16.0,
            sidebar_width: 232.0,
            list_width: 384.0,
            corner_radius: 8.0,
            tile_radius: 14.0,
            tile_min_width: 300.0,
            tile_spacing: 16.0,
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
            ] {
                assert!(valid(&v), "{v}");
            }
        }
        assert!(category_palette().iter().all(|c| valid(c)));
        assert!(AVATAR_COLORS.iter().all(|c| valid(c)));
    }
}
