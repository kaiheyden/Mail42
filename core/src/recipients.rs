//! „Nur Mails an mich“ (Kai 12.12.2026): In einem Familienpostfach landen Mails an mehrere Adressen. Pro
//! Konto lassen sich die eigenen Adressen wählen; dann fassen KI-Aufräumen und Deep Thought nur Mails an
//! diese Adressen an, und die Mailliste hat den Reiter „An mich“.

use std::collections::{HashMap, HashSet};

use crate::engine::MailEngine;
use crate::error::Result;
use crate::model::AddressCount;
use crate::store::Store;

fn key(account_id: i64) -> String {
    format!("my_addresses.{account_id}")
}

/// Die gewählten eigenen Adressen eines Kontos (klein geschrieben). Leer = nicht eingeschränkt.
pub(crate) fn mine(store: &Store, account_id: i64) -> HashSet<String> {
    store
        .setting(&key(account_id))
        .unwrap_or_default()
        .split(',')
        .map(|a| a.trim().to_lowercase())
        .filter(|a| !a.is_empty())
        .collect()
}

/// Die Adressen der eingerichteten Konten selbst (klein geschrieben). Sie gehören immer dem Nutzer.
pub(crate) fn account_addresses(store: &Store) -> HashSet<String> {
    let mut out: HashSet<String> = store.accounts().unwrap_or_default().into_iter().map(|a| a.email.trim().to_lowercase()).collect();
    // gmail.com und googlemail.com sind dasselbe Postfach.
    for a in out.clone() {
        if let Some(user) = a.strip_suffix("@googlemail.com") {
            out.insert(format!("{user}@gmail.com"));
        } else if let Some(user) = a.strip_suffix("@gmail.com") {
            out.insert(format!("{user}@googlemail.com"));
        }
    }
    out.remove("");
    out
}

/// Alle Konten mit Auswahl, für viele Mails auf einmal. Kai 12.12.2026: Mails an die Adresse eines anderen
/// eigenen Kontos (z. B. an die Googlemail-Adresse, die ins Familienpostfach weitergeleitet wird) gelten auch
/// als meine, sonst fielen sie durch die Auswahl.
pub(crate) fn all_mine(store: &Store) -> HashMap<i64, HashSet<String>> {
    let own = account_addresses(store);
    store
        .accounts()
        .unwrap_or_default()
        .into_iter()
        .map(|a| (a.id, a.email.trim().to_lowercase(), mine(store, a.id)))
        .filter(|(_, _, set)| !set.is_empty())
        .map(|(id, this, mut set)| {
            // Die Adresse dieses Kontos selbst wählt der Nutzer (Familienpostfach), die der anderen Konten zählen immer.
            set.extend(own.iter().filter(|a| **a != this).cloned());
            (id, set)
        })
        .collect()
}

/// Geht die Mail an mich? Ohne Auswahl im Konto: ja (dann ist alles „meins“).
pub(crate) fn to_me(chosen: &HashMap<i64, HashSet<String>>, account_id: i64, to_list: &str) -> bool {
    match chosen.get(&account_id) {
        None => true,
        Some(set) => to_list
            .split(',')
            .map(|a| a.trim().to_lowercase())
            .any(|a| set.contains(&a)),
    }
}

#[uniffi::export]
impl MailEngine {
    /// Die Empfänger-Adressen, die in den Mails dieses Kontos vorkommen (ohne Gesendet), häufigste zuerst,
    /// höchstens 30. `mine` sagt, ob die Adresse als eigene gewählt ist.
    pub fn recipient_addresses(&self, account_id: i64) -> Result<Vec<AddressCount>> {
        let s = self.store();
        let chosen = mine(&s, account_id);
        // Adressen anderer eigener Konten zeigt die Auswahl nicht (die zählen ohnehin als meine), nur die
        // Adresse dieses Kontos selbst und fremde Adressen. Sonst stünde die Googlemail-Adresse doppelt da.
        let this = s.account(account_id).map(|a| a.email.trim().to_lowercase()).unwrap_or_default();
        let others: HashSet<String> = account_addresses(&s).into_iter().filter(|a| *a != this).collect();
        let mut st = s.conn.prepare(
            "SELECT m.to_list FROM messages m JOIN folders f ON f.id=m.folder_id
             WHERE m.account_id=?1 AND f.role NOT IN ('sent','drafts')",
        )?;
        let mut count: HashMap<String, u32> = HashMap::new();
        for list in st.query_map([account_id], |r| r.get::<_, String>(0))? {
            let list = list?;
            let seen: HashSet<String> = list
                .split(',')
                .map(|a| a.trim().to_lowercase())
                .filter(|a| a.contains('@'))
                .collect();
            for a in seen {
                if !others.contains(&a) {
                    *count.entry(a).or_default() += 1;
                }
            }
        }
        // Eigene Adressen, die (noch) in keiner Mail stehen, trotzdem zeigen.
        for a in &chosen {
            count.entry(a.clone()).or_default();
        }
        let mut out: Vec<AddressCount> = count
            .into_iter()
            .map(|(address, count)| AddressCount { mine: chosen.contains(&address), address, count })
            .collect();
        out.sort_by(|a, b| b.mine.cmp(&a.mine).then(b.count.cmp(&a.count)).then(a.address.cmp(&b.address)));
        out.truncate(30);
        Ok(out)
    }

    /// Die eigenen Adressen eines Kontos (leer = alle Mails gelten als meine).
    pub fn my_addresses(&self, account_id: i64) -> Vec<String> {
        let mut v: Vec<String> = mine(&self.store(), account_id).into_iter().collect();
        v.sort();
        v
    }

    /// Eigene Adressen eines Kontos setzen; eine leere Liste hebt die Einschränkung auf.
    pub fn set_my_addresses(&self, account_id: i64, addresses: Vec<String>) -> Result<()> {
        let list: Vec<String> = addresses
            .iter()
            .map(|a| a.trim().to_lowercase())
            .filter(|a| a.contains('@'))
            .collect();
        let s = self.store();
        if list.is_empty() {
            s.delete_setting(&key(account_id))
        } else {
            s.set_setting(&key(account_id), &list.join(","))
        }
    }

    /// Hat irgendein Konto eigene Adressen gewählt? Dann zeigt die Liste den Reiter „An mich“.
    pub fn has_my_addresses(&self) -> bool {
        !all_mine(&self.store()).is_empty()
    }
}

#[cfg(test)]
mod tests {
    use crate::engine::tests::engine;

    #[test]
    fn only_mails_to_my_addresses_count_as_mine() {
        let (e, _d) = engine();
        e.add_demo_account().unwrap();
        let account = e.accounts().unwrap()[0].id;
        let found = e.recipient_addresses(account).unwrap();
        assert!(!found.is_empty());
        assert!(!e.has_my_addresses());
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        assert!(rows.iter().all(|r| r.to_me));
        e.set_my_addresses(account, vec!["niemand@example.org".into()]).unwrap();
        assert!(e.has_my_addresses());
        assert_eq!(e.my_addresses(account), vec!["niemand@example.org"]);
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        assert!(rows.iter().all(|r| !r.to_me));
        let first = found[0].address.clone();
        e.set_my_addresses(account, vec![first]).unwrap();
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        assert!(rows.iter().any(|r| r.to_me));
        assert!(e.recipient_addresses(account).unwrap()[0].mine);
        e.set_my_addresses(account, vec![]).unwrap();
        assert!(!e.has_my_addresses());
    }
}
