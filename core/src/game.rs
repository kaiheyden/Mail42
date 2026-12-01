//! „Keine Panik“: das versteckte Mini-Spiel hinter der 42.
//!
//! Ein eigenes kleines Weltraum-Spiel: Ein Postschiff verteidigt den Posteingang gegen eine Flotte
//! galaktischer Bürokraten. Hier stehen Texte, Figuren, Punkte, Tempo und Töne, damit Windows und Mac
//! dasselbe Spiel zeigen. Gezeichnet und gesteuert wird in der jeweiligen App.

/// Eine Sorte Gegner.
#[derive(Debug, Clone, uniffi::Record)]
pub struct GameEnemy {
    /// Kennung für die Zeichnung: `clerk`, `chief` oder `poet`.
    pub kind: String,
    pub name: String,
    pub points: u32,
    /// Körperfarbe (#RRGGBB).
    pub color: String,
    /// So viele Reihen dieser Sorte stehen in der Formation (von oben nach unten: poet, chief, clerk).
    pub rows: u32,
}

/// Ein kurzer Ton: gleitet von `from_hz` nach `to_hz`.
#[derive(Debug, Clone, uniffi::Record)]
pub struct GameSound {
    /// `shoot`, `hit`, `lost`, `towel`, `wave` oder `over`.
    pub name: String,
    pub from_hz: u32,
    pub to_hz: u32,
    pub millis: u32,
    /// Rechteckwelle (kantig, wie alte Spielautomaten) statt Sinus.
    pub square: bool,
}

/// Alles, was das Spiel braucht.
#[derive(Debug, Clone, uniffi::Record)]
pub struct GameSpec {
    pub title: String,
    pub subtitle: String,
    /// Bedienung in einer Zeile.
    pub hint: String,
    pub start_message: String,
    /// `{n}` wird durch die Nummer der nächsten Welle ersetzt.
    pub wave_message: String,
    pub towel_message: String,
    pub hit_message: String,
    /// Erscheint, wenn der Punktestand 42 erreicht (die App rundet beim ersten Überschreiten auf genau 42).
    pub answer_message: String,
    pub over_title: String,
    /// Eine davon steht unter „Game over“.
    pub over_lines: Vec<String>,
    pub again_label: String,
    pub close_label: String,
    pub score_label: String,
    pub best_label: String,
    pub lives_label: String,
    pub enemies: Vec<GameEnemy>,
    /// Was die Dichter herunterwerfen: einzelne Wörter miserabler Gedichte.
    pub poem_words: Vec<String>,
    /// Aufschriften der Formulare, die die Sachbearbeiter fallen lassen.
    pub form_labels: Vec<String>,
    pub sounds: Vec<GameSound>,
    /// Spielfeld in gedachten Punkten; die App skaliert es auf ihr Fenster.
    pub field_width: u32,
    pub field_height: u32,
    pub columns: u32,
    pub lives: u32,
    pub max_lives: u32,
    /// Sekunden zwischen zwei Handtüchern.
    pub towel_seconds: u32,
}

fn s(v: &str) -> String {
    v.to_string()
}

pub(crate) fn spec() -> GameSpec {
    let enemy = |kind: &str, name: &str, points: u32, color: &str, rows: u32| GameEnemy {
        kind: s(kind),
        name: s(name),
        points,
        color: s(color),
        rows,
    };
    let sound = |name: &str, from_hz: u32, to_hz: u32, millis: u32, square: bool| GameSound {
        name: s(name),
        from_hz,
        to_hz,
        millis,
        square,
    };
    GameSpec {
        title: s("KEINE PANIK"),
        subtitle: s("Die galaktische Bauaufsicht will deinen Posteingang für eine Umgehungsstraße abreißen."),
        hint: s("← → bewegen   ·   Leertaste feuern   ·   M Ton   ·   Esc beenden"),
        start_message: s("Keine Panik. Leertaste drücken."),
        wave_message: s("Antrag abgewehrt. Nächste Abteilung: {n}"),
        towel_message: s("Handtuch dabei. Alles gut."),
        hit_message: s("Formular 27b/6 hat dich erwischt."),
        answer_message: s("42 Punkte. Das ist die Antwort. Die Frage war nur eine andere."),
        over_title: s("ANTRAG ABGELEHNT"),
        over_lines: vec![
            s("Der Widerspruch ist in dreifacher Ausfertigung einzureichen."),
            s("Die Pläne lagen 50 Jahre im Keller aus. Du hättest ja nachsehen können."),
            s("Meistens harmlos. Diesmal nicht."),
            s("Bitte ziehen Sie eine Nummer. Aktuell wird 41 aufgerufen."),
        ],
        again_label: s("Noch einmal (Enter)"),
        close_label: s("Zurück zu den Mails (Esc)"),
        score_label: s("PUNKTE"),
        best_label: s("REKORD"),
        lives_label: s("HANDTÜCHER"),
        enemies: vec![
            enemy("poet", "Amtsdichter", 3, "#B58BD6", 1),
            enemy("chief", "Abteilungsleiter", 2, "#E0A64B", 1),
            enemy("clerk", "Sachbearbeiter", 1, "#7FB069", 2),
        ],
        poem_words: vec![
            s("Oh!"),
            s("Schwurbel"),
            s("Grützquark"),
            s("Blubberlurch"),
            s("Seufz"),
            s("Wabbelmoos"),
            s("Ächz"),
            s("Glibberreim"),
        ],
        form_labels: vec![s("27b/6"), s("A38"), s("§42"), s("3-fach")],
        sounds: vec![
            sound("shoot", 880, 440, 90, true),
            sound("hit", 220, 660, 110, true),
            sound("lost", 330, 70, 420, true),
            sound("towel", 520, 1040, 260, false),
            sound("wave", 440, 1320, 380, false),
            sound("over", 300, 50, 900, true),
        ],
        field_width: 800,
        field_height: 600,
        columns: 9,
        lives: 3,
        max_lives: 5,
        towel_seconds: 18,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spec_is_playable() {
        let g = spec();
        assert!(g.enemies.iter().map(|e| e.rows).sum::<u32>() >= 3);
        assert!(g.columns >= 5 && g.lives >= 1 && g.max_lives >= g.lives);
        for name in ["shoot", "hit", "lost", "towel", "wave", "over"] {
            assert!(
                g.sounds.iter().any(|x| x.name == name && x.millis > 0),
                "Ton fehlt: {name}"
            );
        }
        assert!(!g.poem_words.is_empty() && !g.form_labels.is_empty() && !g.over_lines.is_empty());
        assert!(g.wave_message.contains("{n}"));
    }
}
