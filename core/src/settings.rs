//! Einstellungen, die auf allen Plattformen gleich sind.

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ThemeMode {
    /// Folgt der Einstellung des Betriebssystems.
    System,
    Light,
    Dark,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FontScale {
    Small,
    Medium,
    Large,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Density {
    /// Für Vielleser: mehr Zeilen auf dem Bildschirm.
    Compact,
    /// Standard: luftig.
    Comfortable,
    /// Dazwischen: etwas dichter als luftig, mit einer Zeile Vorschau. Steht absichtlich am Ende,
    /// damit die Nummern der anderen Werte für ältere Oberflächen gleich bleiben.
    Medium,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AiProvider {
    Claude,
    /// Eigene KI im Firmennetz (Schnittstelle wird in Phase 3 festgelegt).
    Local,
    /// OpenAI (ChatGPT) mit eigenem Schlüssel. Steht wie Gemini am Ende, damit die Nummern
    /// der älteren Werte gleich bleiben.
    OpenAi,
    /// Gemini von Google mit eigenem Schlüssel.
    Gemini,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct AppSettings {
    pub theme_mode: ThemeMode,
    /// Leer = Systemschrift (Segoe UI Variable auf Windows, SF Pro auf dem Mac).
    pub font_family: String,
    pub font_scale: FontScale,
    pub density: Density,
    pub ai_enabled: bool,
    pub ai_provider: AiProvider,
    /// Beim Start den Homescreen statt des Posteingangs zeigen.
    pub start_on_home: bool,
    /// Den kurzen „42“-Startbildschirm zeigen.
    pub show_intro: bool,
    /// Signatur, die unter jede neue Mail gesetzt wird (leer = keine).
    pub signature: String,
    /// Bei neuer Mail eine Windows-Benachrichtigung zeigen (nur wenn Mail42 nicht im Vordergrund ist).
    pub notifications: bool,
    /// Die Startseite ist wie im Leitstand immer dunkel, auch wenn der Rest hell ist.
    pub home_dark: bool,
    /// Name der Firma für die Titelleiste, leer = keiner.
    pub company_name: String,
    /// Pfad zum Firmenlogo für die Startseite, leer = keins.
    pub company_logo: String,
}

impl Default for AppSettings {
    fn default() -> Self {
        AppSettings {
            theme_mode: ThemeMode::System,
            font_family: String::new(),
            font_scale: FontScale::Medium,
            density: Density::Comfortable,
            ai_enabled: false,
            ai_provider: AiProvider::Claude,
            start_on_home: true,
            show_intro: true,
            signature: String::new(),
            notifications: true,
            home_dark: true,
            company_name: String::new(),
            company_logo: String::new(),
        }
    }
}

impl AppSettings {
    pub(crate) fn to_pairs(&self) -> Vec<(&'static str, String)> {
        vec![
            (
                "theme_mode",
                match self.theme_mode {
                    ThemeMode::System => "system",
                    ThemeMode::Light => "light",
                    ThemeMode::Dark => "dark",
                }
                .into(),
            ),
            ("font_family", self.font_family.clone()),
            (
                "font_scale",
                match self.font_scale {
                    FontScale::Small => "small",
                    FontScale::Medium => "medium",
                    FontScale::Large => "large",
                }
                .into(),
            ),
            (
                "density",
                match self.density {
                    Density::Compact => "compact",
                    Density::Comfortable => "comfortable",
                    Density::Medium => "medium",
                }
                .into(),
            ),
            ("ai_enabled", if self.ai_enabled { "1" } else { "0" }.into()),
            (
                "ai_provider",
                match self.ai_provider {
                    AiProvider::Claude => "claude",
                    AiProvider::Local => "local",
                    AiProvider::OpenAi => "openai",
                    AiProvider::Gemini => "gemini",
                }
                .into(),
            ),
            (
                "start_on_home",
                if self.start_on_home { "1" } else { "0" }.into(),
            ),
            ("show_intro", if self.show_intro { "1" } else { "0" }.into()),
            ("signature", self.signature.clone()),
            (
                "notifications",
                if self.notifications { "1" } else { "0" }.into(),
            ),
            ("home_dark", if self.home_dark { "1" } else { "0" }.into()),
            ("company_name", self.company_name.clone()),
            ("company_logo", self.company_logo.clone()),
        ]
    }

    pub(crate) fn from_lookup(get: impl Fn(&str) -> Option<String>) -> Self {
        let d = AppSettings::default();
        AppSettings {
            theme_mode: match get("theme_mode").as_deref() {
                Some("light") => ThemeMode::Light,
                Some("dark") => ThemeMode::Dark,
                _ => d.theme_mode,
            },
            font_family: get("font_family").unwrap_or(d.font_family),
            font_scale: match get("font_scale").as_deref() {
                Some("small") => FontScale::Small,
                Some("large") => FontScale::Large,
                _ => d.font_scale,
            },
            density: match get("density").as_deref() {
                Some("compact") => Density::Compact,
                Some("medium") => Density::Medium,
                _ => d.density,
            },
            ai_enabled: get("ai_enabled").map(|v| v == "1").unwrap_or(d.ai_enabled),
            ai_provider: match get("ai_provider").as_deref() {
                Some("local") => AiProvider::Local,
                Some("openai") => AiProvider::OpenAi,
                Some("gemini") => AiProvider::Gemini,
                _ => d.ai_provider,
            },
            start_on_home: get("start_on_home")
                .map(|v| v == "1")
                .unwrap_or(d.start_on_home),
            show_intro: get("show_intro").map(|v| v == "1").unwrap_or(d.show_intro),
            signature: get("signature").unwrap_or(d.signature),
            notifications: get("notifications")
                .map(|v| v == "1")
                .unwrap_or(d.notifications),
            home_dark: get("home_dark").map(|v| v == "1").unwrap_or(d.home_dark),
            company_name: get("company_name").unwrap_or(d.company_name),
            company_logo: get("company_logo").unwrap_or(d.company_logo),
        }
    }
}
