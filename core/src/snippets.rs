//! Textbausteine: häufige Antworten, die man beim Schreiben mit zwei Klicks einfügt.
//! Platzhalter: `{vorname}` und `{name}` des ersten Empfängers, `{datum}` für heute.

use crate::error::{Mail42Error, Result};
use crate::model::TextSnippet;
use crate::store::Store;

const KEY: &str = "snippets";

fn starters() -> Vec<TextSnippet> {
    let make = |id: &str, title: &str, text: &str| TextSnippet {
        id: id.into(),
        title: title.into(),
        text: text.into(),
    };
    vec![
        make(
            "start-1",
            "Danke, wir melden uns",
            "Hallo {vorname},\n\nvielen Dank für Ihre Nachricht. Wir kümmern uns darum und melden uns in Kürze bei Ihnen.",
        ),
        make(
            "start-2",
            "Termin bestätigen",
            "Hallo {vorname},\n\ngern bestätige ich Ihnen den Termin. Sollte etwas dazwischenkommen, geben Sie mir bitte kurz Bescheid.",
        ),
        make(
            "start-3",
            "Unterlagen im Anhang",
            "Hallo {vorname},\n\nanbei erhalten Sie die gewünschten Unterlagen. Bei Fragen bin ich gern für Sie da.",
        ),
    ]
}

/// Alle Textbausteine in der gespeicherten Reihenfolge. Beim ersten Mal drei Beispiele.
pub(crate) fn all(store: &Store) -> Vec<TextSnippet> {
    match store.setting(KEY) {
        None => starters(),
        Some(raw) => serde_json::from_str::<Vec<(String, String, String)>>(&raw)
            .unwrap_or_default()
            .into_iter()
            .map(|(id, title, text)| TextSnippet { id, title, text })
            .collect(),
    }
}

fn write(store: &Store, list: &[TextSnippet]) -> Result<()> {
    let plain: Vec<(&str, &str, &str)> = list
        .iter()
        .map(|s| (s.id.as_str(), s.title.as_str(), s.text.as_str()))
        .collect();
    let raw = serde_json::to_string(&plain)
        .map_err(|e| Mail42Error::InvalidInput(format!("Textbaustein: {e}")))?;
    store.set_setting(KEY, &raw)
}

/// Legt einen Baustein an (leere `id`) oder ändert ihn.
pub(crate) fn save(store: &Store, snippet: TextSnippet) -> Result<TextSnippet> {
    let title = snippet.title.trim().to_string();
    let text = snippet.text.replace("\r\n", "\n").trim_end().to_string();
    if title.is_empty() {
        return Err(Mail42Error::InvalidInput(
            "Der Textbaustein braucht einen Namen.".into(),
        ));
    }
    if text.trim().is_empty() {
        return Err(Mail42Error::InvalidInput(
            "Der Textbaustein braucht einen Text.".into(),
        ));
    }
    let mut list = all(store);
    let saved = if let Some(existing) = list
        .iter_mut()
        .find(|s| s.id == snippet.id && !s.id.is_empty())
    {
        existing.title = title;
        existing.text = text;
        existing.clone()
    } else {
        let mut n = list.len() + 1;
        while list.iter().any(|s| s.id == format!("b{n}")) {
            n += 1;
        }
        let new = TextSnippet {
            id: format!("b{n}"),
            title,
            text,
        };
        list.push(new.clone());
        new
    };
    write(store, &list)?;
    Ok(saved)
}

pub(crate) fn delete(store: &Store, id: &str) -> Result<()> {
    let mut list = all(store);
    list.retain(|s| s.id != id);
    write(store, &list)
}

/// Name des ersten Empfängers aus dem „An“-Feld, ohne Adresse. Leer, wenn nur eine Adresse dasteht.
fn first_name_of(to: &str) -> (String, String) {
    let first = to.split(';').next().unwrap_or_default();
    let name = match first.find('<') {
        Some(i) => &first[..i],
        None => "",
    };
    let name = name.trim().trim_matches('"').trim();
    // „Nachname, Vorname“ drehen wir um.
    let name = match name.split_once(',') {
        Some((last, first)) if !first.trim().is_empty() => {
            format!("{} {}", first.trim(), last.trim())
        }
        _ => name
            .split(',')
            .next()
            .unwrap_or_default()
            .trim()
            .to_string(),
    };
    let given = name
        .split_whitespace()
        .next()
        .unwrap_or_default()
        .to_string();
    (given, name)
}

/// Setzt die Platzhalter ein. Fehlt der Name, verschwindet der Platzhalter samt Leerzeichen davor,
/// aus „Hallo {vorname},“ wird dann „Hallo,“.
pub(crate) fn fill(text: &str, to: &str, today: &str) -> String {
    let (given, name) = first_name_of(to);
    let put = |text: String, key: &str, value: &str| {
        if value.is_empty() {
            text.replace(&format!(" {key}"), "").replace(key, "")
        } else {
            text.replace(key, value)
        }
    };
    let text = put(text.to_string(), "{vorname}", &given);
    let text = put(text, "{name}", &name);
    text.replace("{datum}", today)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fills_names_and_date() {
        let t = "Hallo {vorname},\nIhr Termin am {datum}. ({name})";
        assert_eq!(
            fill(t, "Simone Klug <s@klug.example>; x@y.example", "01.12.2026"),
            "Hallo Simone,\nIhr Termin am 01.12.2026. (Simone Klug)"
        );
        assert_eq!(
            fill(t, "\"Klug, Simone\" <s@klug.example>", "01.12.2026"),
            "Hallo Simone,\nIhr Termin am 01.12.2026. (Simone Klug)"
        );
    }

    #[test]
    fn missing_name_leaves_no_gap() {
        assert_eq!(fill("Hallo {vorname},", "s@klug.example", ""), "Hallo,");
        assert_eq!(fill("Hallo {vorname},", "", ""), "Hallo,");
    }
}
