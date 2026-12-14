//! Regeln für neue Mails (Kai, 13.12.2026: „Regeln / Filter“ wie bei Outlook und Thunderbird).
//!
//! Eine Regel prüft neue Mails im Eingang: Absender, Empfänger und Betreff enthalten bestimmte
//! Wörter (mehrere Möglichkeiten mit Komma getrennt, z. B. „amazon.de, ebay.de“). Alle ausgefüllten
//! Felder müssen passen. Dann tut sie eins: in einen Ordner verschieben, archivieren, löschen,
//! markieren, als gelesen setzen oder eine Kategorie geben. Auf Wunsch zusätzlich als gelesen.
//!
//! Die Regeln laufen auf dem Gerät nach jedem Abgleich (wie die Filter von Thunderbird und die
//! „nur auf dem Client“-Regeln von Outlook), nur für Mails, die nach dem Anlegen der Regel
//! angekommen sind. Vorhandene Mails sortiert nur „Jetzt anwenden“. Verschiebt eine Regel eine
//! Mail, prüfen die Regeln danach nichts mehr an ihr. Gespeichert als JSON in `mail_rules`.

use serde_json::{json, Value};

use crate::engine::MailEngine;
use crate::error::{Mail42Error, Result};
use crate::model::FolderRole;
use crate::store::{MessageFilter, MsgRow, Store};

const KEY: &str = "mail_rules";
/// Bis zu welcher Nachrichtennummer die Regeln schon geschaut haben.
const SEEN: &str = "mail_rules_seen";

/// Was eine Regel mit einer passenden Mail tut.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RuleAction {
    /// In den Ordner `folder_key` verschieben (nur bei Regeln für ein Konto).
    Move,
    Archive,
    /// In den Papierkorb.
    Delete,
    MarkRead,
    Flag,
    /// Kategorie `category` setzen.
    Category,
}

/// Eine Regel. `id` 0 heißt: neu, beim Speichern vergibt Mail42 eine Nummer.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MailRule {
    pub id: i64,
    pub name: String,
    pub enabled: bool,
    /// 0 = alle Konten.
    pub account_id: i64,
    /// Wörter im Absender (Name oder Adresse), mit Komma getrennt: eins davon muss vorkommen.
    pub from_contains: String,
    /// Wörter in den Empfängern (An/Cc).
    pub to_contains: String,
    /// Wörter im Betreff.
    pub subject_contains: String,
    pub action: RuleAction,
    /// `folder:N` bei [`RuleAction::Move`].
    pub folder_key: String,
    /// Name der Kategorie bei [`RuleAction::Category`].
    pub category: String,
    /// Zusätzlich als gelesen setzen.
    pub mark_read: bool,
    /// Ab wann die Regel neue Mails prüft (Unix-Zeit, vom Kern gesetzt).
    pub since: i64,
}

fn words(text: &str) -> Vec<String> {
    text.split([',', ';', '\n'])
        .map(|w| w.trim().to_lowercase())
        .filter(|w| !w.is_empty())
        .collect()
}

fn any_in(field: &str, wanted: &str) -> bool {
    let wanted = words(wanted);
    if wanted.is_empty() {
        return true;
    }
    let field = field.to_lowercase();
    wanted.iter().any(|w| field.contains(w.as_str()))
}

/// Passt die Regel auf diese Mail? Eine Regel ohne jede Bedingung passt nie (sie würde alles treffen).
fn matches(rule: &MailRule, m: &MsgRow) -> bool {
    if words(&rule.from_contains).is_empty()
        && words(&rule.to_contains).is_empty()
        && words(&rule.subject_contains).is_empty()
    {
        return false;
    }
    (rule.account_id == 0 || rule.account_id == m.account_id)
        && any_in(&format!("{} {}", m.from_name, m.from_email), &rule.from_contains)
        && any_in(&m.to_list, &rule.to_contains)
        && any_in(&m.subject, &rule.subject_contains)
}

const ACTIONS: [(RuleAction, &str); 6] = [
    (RuleAction::Move, "move"),
    (RuleAction::Archive, "archive"),
    (RuleAction::Delete, "delete"),
    (RuleAction::MarkRead, "read"),
    (RuleAction::Flag, "flag"),
    (RuleAction::Category, "category"),
];

fn to_json(r: &MailRule) -> Value {
    let action = ACTIONS.iter().find(|a| a.0 == r.action).map(|a| a.1).unwrap_or("flag");
    json!({
        "id": r.id, "name": r.name, "enabled": r.enabled, "account": r.account_id,
        "from": r.from_contains, "to": r.to_contains, "subject": r.subject_contains,
        "action": action, "folder": r.folder_key, "category": r.category,
        "read": r.mark_read, "since": r.since,
    })
}

fn from_json(v: &Value) -> Option<MailRule> {
    let text = |k: &str| v[k].as_str().unwrap_or("").to_string();
    let action = v["action"].as_str()?;
    Some(MailRule {
        id: v["id"].as_i64()?,
        name: text("name"),
        enabled: v["enabled"].as_bool().unwrap_or(true),
        account_id: v["account"].as_i64().unwrap_or(0),
        from_contains: text("from"),
        to_contains: text("to"),
        subject_contains: text("subject"),
        action: ACTIONS.iter().find(|a| a.1 == action)?.0,
        folder_key: text("folder"),
        category: text("category"),
        mark_read: v["read"].as_bool().unwrap_or(false),
        since: v["since"].as_i64().unwrap_or(0),
    })
}

fn load(store: &Store) -> Vec<MailRule> {
    store
        .setting(KEY)
        .and_then(|v| serde_json::from_str::<Vec<Value>>(&v).ok())
        .map(|list| list.iter().filter_map(from_json).collect())
        .unwrap_or_default()
}

fn save(store: &Store, rules: &[MailRule]) -> Result<()> {
    let list: Vec<Value> = rules.iter().map(to_json).collect();
    store.set_setting(KEY, &Value::Array(list).to_string())
}

/// Prüft eine Regel, bevor sie gespeichert wird. Gibt eine verständliche Meldung zurück.
fn check(store: &Store, rule: &MailRule) -> Result<()> {
    let bad = |t: &str| Err(Mail42Error::InvalidInput(t.into()));
    if words(&rule.from_contains).is_empty()
        && words(&rule.to_contains).is_empty()
        && words(&rule.subject_contains).is_empty()
    {
        return bad("Trag mindestens bei Absender, Empfänger oder Betreff etwas ein.");
    }
    match rule.action {
        RuleAction::Move => {
            let Some(id) = rule.folder_key.strip_prefix("folder:").and_then(|v| v.parse::<i64>().ok()) else {
                return bad("Wähle den Ordner, in den die Mails sollen.");
            };
            let f = store.folder(id).map_err(|_| Mail42Error::InvalidInput("Diesen Ordner gibt es nicht mehr.".into()))?;
            if rule.account_id != 0 && f.account_id != rule.account_id {
                return bad("Der Ordner gehört zu einem anderen Konto.");
            }
        }
        RuleAction::Category if rule.category.trim().is_empty() => return bad("Gib der Kategorie einen Namen."),
        _ => {}
    }
    Ok(())
}

impl MailEngine {
    /// Wendet die Regeln auf neue Mails im Eingang an (nach jedem Abgleich). Liefert, wie viele Mails
    /// eine Regel bearbeitet hat. Verschobenes geht gleich zum Server.
    pub(crate) fn apply_rules_to_new(&self) -> u32 {
        let (rules, todo) = {
            let s = self.store();
            let rules: Vec<MailRule> = load(&s).into_iter().filter(|r| r.enabled).collect();
            let seen: i64 = s.setting(SEEN).and_then(|v| v.parse().ok()).unwrap_or(0);
            // Nur die neuen Mails laden, nicht jedes Mal den ganzen Eingang (Tempo, Kai 14.12.2026).
            let top = s.max_message_id().unwrap_or(seen).max(seen);
            let _ = s.set_setting(SEEN, &top.to_string());
            if rules.is_empty() || top == seen {
                return 0;
            }
            let Ok(todo) = s.list(&MessageFilter::InboxAfter(seen), None, 100_000) else { return 0 };
            (rules, todo)
        };
        let mut n = 0;
        for m in todo {
            // Nur, was seit dem Anlegen der Regel angekommen ist (eine Stunde Spielraum für Uhren).
            let fresh: Vec<&MailRule> = rules.iter().filter(|r| m.date >= r.since - 3600).collect();
            if self.apply_rules(&fresh, &m) {
                n += 1;
            }
        }
        if n > 0 {
            let _ = self.push_changes();
        }
        n
    }

    /// Alle passenden Regeln auf eine Mail. Nach dem ersten Verschieben ist Schluss.
    fn apply_rules(&self, rules: &[&MailRule], m: &MsgRow) -> bool {
        let mut did = false;
        for rule in rules {
            if !matches(rule, m) {
                continue;
            }
            did = true;
            if rule.mark_read || rule.action == RuleAction::MarkRead {
                let _ = self.set_read(m.id, true);
            }
            let moved = match rule.action {
                RuleAction::Move => self.move_messages(vec![m.id], rule.folder_key.clone()).is_ok(),
                RuleAction::Archive => self.archive_messages(vec![m.id]).is_ok(),
                RuleAction::Delete => self.delete_messages(vec![m.id]).is_ok(),
                RuleAction::Flag => {
                    let _ = self.set_flagged(m.id, true);
                    false
                }
                RuleAction::Category => {
                    let _ = self.set_category(vec![m.id], rule.category.trim().to_string(), true);
                    false
                }
                RuleAction::MarkRead => false,
            };
            if moved {
                break;
            }
        }
        did
    }
}

#[uniffi::export]
impl MailEngine {
    /// Alle Regeln in ihrer Reihenfolge.
    pub fn mail_rules(&self) -> Vec<MailRule> {
        load(&self.store())
    }

    /// Legt eine Regel an (`id` 0) oder ändert sie. Gibt sie mit Nummer zurück.
    pub fn save_mail_rule(&self, rule: MailRule) -> Result<MailRule> {
        let s = self.store();
        check(&s, &rule)?;
        let mut rules = load(&s);
        let mut rule = rule;
        rule.name = rule.name.trim().to_string();
        if rule.name.is_empty() {
            rule.name = default_name(&rule);
        }
        if rule.id == 0 {
            rule.id = rules.iter().map(|r| r.id).max().unwrap_or(0) + 1;
            rule.since = chrono::Utc::now().timestamp();
            rules.push(rule.clone());
        } else if let Some(old) = rules.iter_mut().find(|r| r.id == rule.id) {
            rule.since = if old.since > 0 { old.since } else { chrono::Utc::now().timestamp() };
            *old = rule.clone();
        } else {
            return Err(Mail42Error::InvalidInput("Diese Regel gibt es nicht mehr.".into()));
        }
        save(&s, &rules)?;
        Ok(rule)
    }

    pub fn delete_mail_rule(&self, id: i64) -> Result<()> {
        let s = self.store();
        let rules: Vec<MailRule> = load(&s).into_iter().filter(|r| r.id != id).collect();
        save(&s, &rules)
    }

    /// Ändert die Reihenfolge (Liste der Nummern von oben nach unten).
    pub fn order_mail_rules(&self, ids: Vec<i64>) -> Result<()> {
        let s = self.store();
        let mut rules = load(&s);
        rules.sort_by_key(|r| ids.iter().position(|i| *i == r.id).unwrap_or(usize::MAX));
        save(&s, &rules)
    }

    /// Wie viele Mails im Eingang die Regel jetzt treffen würde (für die Vorschau beim Bearbeiten).
    pub fn mail_rule_matches(&self, rule: MailRule) -> u32 {
        let s = self.store();
        let Ok(inbox) = s.list(&MessageFilter::AllInboxes, None, 100_000) else { return 0 };
        inbox.iter().filter(|m| matches(&rule, m)).count() as u32
    }

    /// Wendet eine gespeicherte Regel auf alle Mails an, die schon im Eingang liegen. Liefert die Anzahl.
    pub fn apply_mail_rule_now(&self, id: i64) -> Result<u32> {
        let (rule, inbox) = {
            let s = self.store();
            let rule = load(&s)
                .into_iter()
                .find(|r| r.id == id)
                .ok_or_else(|| Mail42Error::InvalidInput("Diese Regel gibt es nicht mehr.".into()))?;
            (rule, s.list(&MessageFilter::AllInboxes, None, 100_000)?)
        };
        let mut n = 0;
        for m in inbox.iter().filter(|m| m.role == FolderRole::Inbox) {
            if self.apply_rules(&[&rule], m) {
                n += 1;
            }
        }
        if n > 0 {
            let _ = self.push_changes();
        }
        Ok(n)
    }

    /// Vorschlag für eine neue Regel aus einer Mail: Absender (bei Freemail die Adresse, sonst die
    /// Domain), gleiches Konto, Aktion „Verschieben“ ohne Ordner. Wird erst mit Speichern angelegt.
    pub fn mail_rule_from_message(&self, message_id: i64) -> Result<MailRule> {
        let m = self.store().message(message_id)?;
        let email = m.from_email.to_lowercase();
        let domain = email.split('@').nth(1).unwrap_or("").to_string();
        let from = if domain.is_empty() || crate::chips::is_freemail(&domain) { email } else { domain };
        let who = if m.from_name.trim().is_empty() { from.clone() } else { m.from_name.trim().to_string() };
        Ok(MailRule {
            id: 0,
            name: format!("Mails von {who}"),
            enabled: true,
            account_id: m.account_id,
            from_contains: from,
            to_contains: String::new(),
            subject_contains: String::new(),
            action: RuleAction::Move,
            folder_key: String::new(),
            category: String::new(),
            mark_read: false,
            since: 0,
        })
    }
}

fn default_name(rule: &MailRule) -> String {
    let first = |t: &str| words(t).into_iter().next().unwrap_or_default();
    if !words(&rule.from_contains).is_empty() {
        format!("Mails von {}", first(&rule.from_contains))
    } else if !words(&rule.subject_contains).is_empty() {
        format!("Betreff „{}“", first(&rule.subject_contains))
    } else {
        format!("Mails an {}", first(&rule.to_contains))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rule(from: &str, action: RuleAction) -> MailRule {
        MailRule {
            id: 0,
            name: String::new(),
            enabled: true,
            account_id: 0,
            from_contains: from.into(),
            to_contains: String::new(),
            subject_contains: String::new(),
            action,
            folder_key: String::new(),
            category: String::new(),
            mark_read: false,
            since: 0,
        }
    }

    #[test]
    fn rules_sort_new_mails_but_leave_old_ones_alone() {
        let (e, _dir) = crate::engine::tests::engine();
        e.add_demo_account().unwrap();
        // Vorhandene Mails sind schon „gesehen“: erster Lauf ohne Regeln merkt sich den Stand.
        assert_eq!(e.apply_rules_to_new(), 0);
        let inbox = e.messages("all-inboxes".into(), None).unwrap();
        let first = inbox[0].clone();
        let sender = e.store().message(first.id).unwrap().from_email;

        // Eine Regel ohne Bedingung lässt sich nicht speichern.
        assert!(e.save_mail_rule(rule("", RuleAction::Flag)).is_err());
        // Ordner fehlt beim Verschieben.
        assert!(e.save_mail_rule(rule(&sender, RuleAction::Move)).is_err());

        let mut r = rule(&format!("niemand@x.example, {}", sender.to_uppercase()), RuleAction::Category);
        r.category = "Regel-Test".into();
        r.mark_read = true;
        let saved = e.save_mail_rule(r.clone()).unwrap();
        assert!(saved.id > 0 && saved.since > 0);
        assert!(saved.name.starts_with("Mails von"), "{}", saved.name);
        assert!(e.mail_rule_matches(saved.clone()) >= 1);

        // Alte Mails bleiben, bis man „Jetzt anwenden“ drückt.
        assert_eq!(e.apply_rules_to_new(), 0);
        assert!(!e.store().message(first.id).unwrap().keywords.contains("Regel-Test"));
        let n = e.apply_mail_rule_now(saved.id).unwrap();
        assert!(n >= 1);
        let row = e.store().message(first.id).unwrap();
        assert!(row.keywords.contains("Regel-Test"), "{}", row.keywords);
        assert!(row.seen);

        // Vorschlag aus einer Mail.
        let suggestion = e.mail_rule_from_message(first.id).unwrap();
        assert_eq!(suggestion.account_id, row.account_id);
        assert!(!suggestion.from_contains.is_empty());

        e.delete_mail_rule(saved.id).unwrap();
        assert!(e.mail_rules().is_empty());
    }

    #[test]
    fn a_rule_moves_a_new_mail_and_stops() {
        use crate::model::{AccountKind, Security};
        use crate::store::NewMessage;
        let (e, _dir) = crate::engine::tests::engine();
        let (id, inbox, folder) = {
            let s = e.store();
            let id = s.insert_account(AccountKind::Imap, "Test", "kai@test.example", "#f80", "imap.example", 993, Security::Tls, "kai", "smtp.example", 465, Security::Tls).unwrap();
            let inbox = s.upsert_folder(id, "INBOX", "Eingang", FolderRole::Inbox, 0, ".").unwrap();
            let folder = s.upsert_folder(id, "INBOX.Bestellungen", "Bestellungen", FolderRole::Other, 1, ".").unwrap();
            (id, inbox, folder)
        };
        let put = |uid: u32, from: &str, subject: &str| -> i64 {
            let date = chrono::Local::now();
            let raw = format!(
                "From: {from}\r\nTo: kai@test.example\r\nSubject: {subject}\r\nDate: {}\r\nMessage-ID: <r{uid}@test>\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nHallo\r\n",
                date.to_rfc2822()
            );
            let parsed = crate::mime::summarize(raw.as_bytes(), date.timestamp());
            let s = e.store();
            s.insert_message(id, inbox, &NewMessage { uid, parsed: &parsed, seen: false, flagged: false, answered: false, keywords: &[], raw: Some(raw.as_bytes()) }).unwrap();
            s.list(&MessageFilter::AllInboxes, None, 1000).unwrap().into_iter().find(|m| m.uid == uid).unwrap().id
        };
        let old = put(1, "Amazon <versand@amazon.de>", "Alte Bestellung");
        assert_eq!(e.apply_rules_to_new(), 0);
        let mut r = rule("amazon.de", RuleAction::Move);
        r.account_id = id;
        r.folder_key = format!("folder:{folder}");
        let mut second = rule("amazon", RuleAction::Flag);
        second.account_id = id;
        e.save_mail_rule(r).unwrap();
        e.save_mail_rule(second).unwrap();
        let new_id = put(2, "Amazon <versand@amazon.de>", "Ihre Bestellung");
        let other = put(3, "Anna <anna@kunde.example>", "Angebot");
        assert_eq!(e.apply_rules_to_new(), 1);
        let moved = e.store().message(new_id).unwrap();
        assert_eq!(moved.folder_id, folder);
        // Nach dem Verschieben prüft keine weitere Regel mehr.
        assert!(!moved.flagged);
        assert_eq!(e.store().message(other).unwrap().folder_id, inbox);
        // Die alte Mail bleibt, bis man „Jetzt anwenden“ drückt.
        assert_eq!(e.store().message(old).unwrap().folder_id, inbox);
        // Ein zweiter Lauf tut nichts mehr.
        assert_eq!(e.apply_rules_to_new(), 0);
    }
}
