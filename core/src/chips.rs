//! Frei wählbare Filter-Chips über der Mailliste (Kai, 2026-12-05).
//!
//! „Alle“ steht immer zuerst und ist kein Chip. Danach kommen vordefinierte Chips
//! (Ungelesen, Wichtig, Werbung, Rechnungen, Bestellungen), die man ein- und ausblenden
//! und umsortieren kann, und eigene Chips mit Regeln: Absender oder Domain (z. B.
//! „amazon.de“) und Stichwörter im Betreff. Einzelne Absender lassen sich aus einem Chip
//! ausschließen. Der Kern rechnet aus, welche Mail in welchen Chip gehört
//! (`MessageRow.chips`); die Apps zeigen nur an. Gespeichert als JSON in der Einstellung
//! `list_chips`, nur auf diesem Gerät.

use crate::model::ListChip;
use crate::store::Store;
use serde_json::{json, Value};

const KEY: &str = "list_chips";

/// Freemail-Anbieter: Hier wird beim Aufnehmen die Adresse gemerkt, nicht die ganze Domain.
/// Freemail-Domain? Dann zählt die ganze Adresse, nicht die Domain.
pub(crate) fn is_freemail(domain: &str) -> bool {
    FREEMAIL.contains(&domain)
}

const FREEMAIL: &[&str] = &[
    "gmail.com",
    "googlemail.com",
    "web.de",
    "gmx.de",
    "gmx.net",
    "t-online.de",
    "outlook.com",
    "outlook.de",
    "hotmail.com",
    "hotmail.de",
    "live.com",
    "live.de",
    "icloud.com",
    "me.com",
    "yahoo.com",
    "yahoo.de",
    "aol.com",
    "freenet.de",
    "posteo.de",
    "mailbox.org",
];

fn builtin(id: &str, name: &str, visible: bool, keywords: &[&str]) -> ListChip {
    ListChip {
        id: id.into(),
        name: name.into(),
        builtin: true,
        visible,
        senders: vec![],
        keywords: keywords.iter().map(|s| s.to_string()).collect(),
        excluded: vec![],
    }
}

/// Die vordefinierten Chips in ihrer Grundreihenfolge.
pub fn defaults() -> Vec<ListChip> {
    vec![
        builtin("unread", "Ungelesen", true, &[]),
        builtin("important", "Wichtig", true, &[]),
        builtin("werbung", "Werbung", true, &[]),
        builtin(
            "rechnungen",
            "Rechnungen",
            true,
            &[
                "rechnung",
                "invoice",
                "beleg",
                "quittung",
                "zahlungseingang",
                "auszahlung",
                "gutschrift",
                "mahnung",
                "kontoauszug",
            ],
        ),
        builtin(
            "bestellungen",
            "Bestellungen",
            false,
            &[
                "bestellung",
                "bestellt",
                "versand",
                "versandt",
                "lieferung",
                "zugestellt",
                "sendung",
                "paket",
                "order",
                "erstattung",
                "rücksendung",
            ],
        ),
    ]
}

fn strings(v: &Value, key: &str) -> Vec<String> {
    v.get(key)
        .and_then(|a| a.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|s| s.as_str().map(str::to_string))
                .collect()
        })
        .unwrap_or_default()
}

fn parse(text: &str) -> Vec<ListChip> {
    let Ok(Value::Array(items)) = serde_json::from_str::<Value>(text) else {
        return vec![];
    };
    items
        .iter()
        .filter_map(|v| {
            let id = v.get("id")?.as_str()?.to_string();
            Some(ListChip {
                name: v
                    .get("name")
                    .and_then(|n| n.as_str())
                    .unwrap_or(&id)
                    .to_string(),
                builtin: v.get("builtin").and_then(|b| b.as_bool()).unwrap_or(false),
                visible: v.get("visible").and_then(|b| b.as_bool()).unwrap_or(true),
                senders: strings(v, "senders"),
                keywords: strings(v, "keywords"),
                excluded: strings(v, "excluded"),
                id,
            })
        })
        .collect()
}

fn to_json(chips: &[ListChip]) -> String {
    Value::Array(
        chips
            .iter()
            .map(|c| {
                json!({
                    "id": c.id, "name": c.name, "builtin": c.builtin, "visible": c.visible,
                    "senders": c.senders, "keywords": c.keywords, "excluded": c.excluded,
                })
            })
            .collect(),
    )
    .to_string()
}

/// Gespeicherte Chips; fehlende vordefinierte kommen (ausgeblendet ans Ende) dazu.
pub fn load(store: &Store) -> Vec<ListChip> {
    let Some(text) = store.setting(KEY) else {
        return defaults();
    };
    let mut chips = parse(&text);
    for d in defaults() {
        if !chips.iter().any(|c| c.id == d.id) {
            chips.push(ListChip {
                visible: false,
                ..d
            });
        }
    }
    chips
}

pub fn save(store: &Store, chips: &[ListChip]) -> crate::error::Result<()> {
    // Vordefinierte behalten ihre Grundregeln, eigene brauchen einen Namen.
    let defaults = defaults();
    let clean: Vec<ListChip> = chips
        .iter()
        .filter(|c| !c.name.trim().is_empty())
        .map(|c| {
            let mut c = c.clone();
            c.name = c.name.trim().to_string();
            c.senders = tidy(&c.senders);
            c.excluded = tidy(&c.excluded);
            c.keywords = c
                .keywords
                .iter()
                .map(|k| k.trim().to_lowercase())
                .filter(|k| !k.is_empty())
                .collect();
            c.builtin = defaults.iter().any(|d| d.id == c.id);
            c
        })
        .collect();
    store.set_setting(KEY, &to_json(&clean))
}

fn tidy(list: &[String]) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for s in list {
        let s = s.trim().trim_start_matches('@').to_lowercase();
        if !s.is_empty() && !out.contains(&s) {
            out.push(s);
        }
    }
    out
}

/// Was man beim Aufnehmen eines Absenders merkt: die Domain (amazon.de), bei Freemail die Adresse.
pub fn sender_key(email: &str) -> String {
    let email = email.trim().to_lowercase();
    match email.rsplit_once('@') {
        Some((_, domain)) if !FREEMAIL.contains(&domain) => {
            // Unterdomains wie marketing.amazon.de auf die Hauptdomain kürzen.
            let parts: Vec<&str> = domain.split('.').collect();
            if parts.len() > 2 {
                parts[parts.len() - 2..].join(".")
            } else {
                domain.to_string()
            }
        }
        _ => email,
    }
}

fn sender_matches(rule: &str, email: &str) -> bool {
    if rule.contains('@') {
        email == rule
    } else {
        email.ends_with(&format!("@{rule}")) || email.ends_with(&format!(".{rule}"))
    }
}

/// Was der Kern über eine Mail wissen muss, um sie einem Chip zuzuordnen.
pub struct Facts<'a> {
    pub email: &'a str,
    pub subject: &'a str,
    pub unread: bool,
    pub important: bool,
    pub newsletter: bool,
}

pub fn matches(chip: &ListChip, f: &Facts) -> bool {
    let email = f.email.to_lowercase();
    if chip.excluded.iter().any(|r| sender_matches(r, &email)) {
        return false;
    }
    let special = match chip.id.as_str() {
        "unread" => f.unread,
        "important" => f.important,
        "werbung" => f.newsletter,
        _ => false,
    };
    if special || chip.senders.iter().any(|r| sender_matches(r, &email)) {
        return true;
    }
    let subject = f.subject.to_lowercase();
    chip.keywords.iter().any(|k| subject.contains(k.as_str()))
}

/// Ids der Chips, in die diese Mail gehört (auch ausgeblendete, damit ein Umschalten nichts neu lädt).
pub fn chips_for(chips: &[ListChip], f: &Facts) -> Vec<String> {
    chips
        .iter()
        .filter(|c| matches(c, f))
        .map(|c| c.id.clone())
        .collect()
}

/// Neuer eigener Chip mit eindeutiger Kennung.
pub fn new_id(chips: &[ListChip]) -> String {
    (1..)
        .map(|n| format!("eigen{n}"))
        .find(|id| !chips.iter().any(|c| &c.id == id))
        .unwrap()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn facts<'a>(email: &'a str, subject: &'a str) -> Facts<'a> {
        Facts {
            email,
            subject,
            unread: false,
            important: false,
            newsletter: false,
        }
    }

    #[test]
    fn domain_rule_and_exclusion() {
        let mut chip = ListChip {
            id: "eigen1".into(),
            name: "Amazon".into(),
            builtin: false,
            visible: true,
            senders: vec!["amazon.de".into()],
            keywords: vec![],
            excluded: vec![],
        };
        assert!(matches(&chip, &facts("rueckgabe@amazon.de", "x")));
        assert!(matches(&chip, &facts("news@marketing.amazon.de", "x")));
        assert!(!matches(&chip, &facts("a@notamazon.de", "x")));
        chip.excluded.push("news@marketing.amazon.de".into());
        assert!(!matches(&chip, &facts("news@marketing.amazon.de", "x")));
    }

    #[test]
    fn keywords_and_builtins() {
        let d = defaults();
        let rechnung = d.iter().find(|c| c.id == "rechnungen").unwrap();
        assert!(matches(rechnung, &facts("a@b.de", "Ihre Rechnung Nr. 12")));
        let f = Facts {
            email: "a@b.de",
            subject: "Hallo",
            unread: true,
            important: false,
            newsletter: true,
        };
        let ids = chips_for(&d, &f);
        assert!(ids.contains(&"unread".to_string()) && ids.contains(&"werbung".to_string()));
        assert!(!ids.contains(&"important".to_string()));
    }

    #[test]
    fn sender_key_uses_domain_except_freemail() {
        assert_eq!(sender_key("Rueckgabe@Amazon.de"), "amazon.de");
        assert_eq!(sender_key("x@mail.paypal.de"), "paypal.de");
        assert_eq!(sender_key("max@gmail.com"), "max@gmail.com");
    }

    #[test]
    fn roundtrip_json() {
        let mut d = defaults();
        d[0].visible = false;
        let back = parse(&to_json(&d));
        assert_eq!(back.len(), d.len());
        assert!(!back[0].visible);
        assert_eq!(back[3].keywords, d[3].keywords);
    }
}
