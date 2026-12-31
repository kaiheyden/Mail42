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

/// Ein Extra, das getroffene Gegner manchmal fallen lassen.
#[derive(Debug, Clone, uniffi::Record)]
pub struct GamePowerUp {
    /// `cannons` (links und rechts je eine Kanone dazu), `spread` (Fächer), `rapid` (Dauerfeuer),
    /// `shield` (Schutz), `improbable` (alles wird verrückt).
    pub kind: String,
    pub name: String,
    /// Kurzer Spruch beim Einsammeln.
    pub message: String,
    pub color: String,
    /// So lange hält es (Sekunden).
    pub seconds: u32,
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
    /// Namen der Level (Abteilungen); danach geht es von vorn los, nur schneller.
    pub level_names: Vec<String>,
    /// Jedes so-vielte Level kommt ein Endgegner.
    pub boss_every: u32,
    /// Die Endgegner, der Reihe nach.
    pub boss_names: Vec<String>,
    /// `{name}` wird durch den Namen des Endgegners ersetzt.
    pub boss_message: String,
    pub boss_down_message: String,
    pub power_ups: Vec<GamePowerUp>,
    /// Was im Unwahrscheinlichkeitsfeld aus den Gegnern wird.
    pub improbable_things: Vec<String>,
    /// Zuruf bei Kombos (`{n}` = Faktor).
    pub combo_message: String,
    pub highscore_title: String,
    pub new_record_message: String,
    /// Der Bonus-Gast: ein dickes Alien mit Rüssel, das ab und zu quer durchs Bild hüpft.
    pub bonus_name: String,
    /// Kommt es, steht kurz das hier da.
    pub bonus_hello: String,
    /// Getroffen: `{n}` = Punkte.
    pub bonus_message: String,
    pub bonus_points: u32,
    /// Ungefähr alle so vielen Sekunden.
    pub bonus_seconds: u32,
    /// So oft (Sekunden) fällt das Kanonen-Extra von oben ins Bild, auch ohne Treffer.
    pub cannons_seconds: u32,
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
        level_names: vec![
            s("Poststelle"),
            s("Abteilung für Formblätter"),
            s("Referat Stempel und Siegel"),
            s("Amt für Umgehungsstraßen"),
            s("Hyperraum-Bauaufsicht"),
            s("Beschwerdestelle (geschlossen)"),
            s("Archiv im Keller, Tür mit Leopard"),
            s("Ministerium für Unwahrscheinliches"),
        ],
        boss_every: 4,
        boss_names: vec![
            s("Oberamtsrat Brzlwft"),
            s("Die Dichterkönigin"),
            s("Der Abrissbagger von Planet 7"),
        ],
        boss_message: s("Achtung: {name} persönlich!"),
        boss_down_message: s("Bescheid zugestellt. Widerspruch zwecklos."),
        power_ups: vec![
            GamePowerUp {
                kind: s("cannons"),
                name: s("Kanonen vom Amt"),
                message: s("Zwei Kanonen dazu! Links, Mitte, rechts: genehmigt."),
                color: s("#5BD1FF"),
                seconds: 14,
            },
            GamePowerUp {
                kind: s("spread"),
                name: s("Dreifachstempel"),
                message: s("Dreifachstempel! In dreifacher Ausfertigung."),
                color: s("#FF5FA2"),
                seconds: 10,
            },
            GamePowerUp {
                kind: s("rapid"),
                name: s("Turbotinte"),
                message: s("Turbotinte! Der Füller glüht."),
                color: s("#FFC34D"),
                seconds: 9,
            },
            GamePowerUp {
                kind: s("shield"),
                name: s("Babelfisch"),
                message: s("Babelfisch im Ohr. Formulare prallen ab."),
                color: s("#4DE0C3"),
                seconds: 8,
            },
            GamePowerUp {
                kind: s("improbable"),
                name: s("Unwahrscheinlichkeitsdrive"),
                message: s("Unwahrscheinlichkeitsdrive! Alles ist jetzt etwas anders."),
                color: s("#B98CFF"),
                seconds: 6,
            },
        ],
        improbable_things: vec![
            s("Petunie"),
            s("Pottwal"),
            s("Teetasse"),
            s("Sofa"),
            s("Gummiente"),
        ],
        combo_message: s("Kombo x{n}!"),
        highscore_title: s("BESTENLISTE"),
        new_record_message: s("Neuer Rekord! Bitte drei Durchschläge abheften."),
        bonus_name: s("Rüsselrudi vom Planeten Plumps"),
        bonus_hello: s("Böing! Rüsselrudi hüpft vorbei."),
        bonus_message: s("Rüsselrudi getroffen! +{n}. Er nimmt es sportlich."),
        bonus_points: 42,
        bonus_seconds: 22,
        cannons_seconds: 20,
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
        assert!(g.bonus_points > 0 && g.bonus_seconds > 0 && g.bonus_message.contains("{n}"));
        assert!(g.level_names.len() >= 4 && g.boss_every >= 2 && !g.boss_names.is_empty());
        assert!(g.boss_message.contains("{name}") && g.combo_message.contains("{n}"));
        for kind in ["cannons", "spread", "rapid", "shield", "improbable"] {
            assert!(g.power_ups.iter().any(|p| p.kind == kind && p.seconds > 0));
        }
    }
}
