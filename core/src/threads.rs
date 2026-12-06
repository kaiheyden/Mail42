//! Unterhaltungen: Welche Mails gehören zusammen?
//!
//! Zusammen gehört, was aufeinander antwortet. Das steht in den Kopfzeilen jeder Mail (Message-ID,
//! References, In-Reply-To) und stimmt auch dann, wenn jemand den Betreff ändert oder zwei
//! verschiedene Vorgänge denselben Betreff haben. Nur wenn einer Antwort diese Angaben fehlen
//! (manche Programme lassen sie weg), hilft der Betreff aus: „AW: Angebot“ hängt sich an die
//! letzte frühere Mail mit dem Betreff „Angebot“.

use std::collections::HashMap;

use crate::store::MsgRow;

/// Betreff ohne „AW:“, „Re:“, „WG:“, „Fwd:“ davor, klein geschrieben. Dazu: stand so etwas davor?
fn base_subject(subject: &str) -> (String, bool) {
    let mut s = subject.trim();
    let mut reply = false;
    while let Some(cut) = s.find(':') {
        let prefix = s[..cut].trim().to_lowercase();
        if !matches!(
            prefix.as_str(),
            "aw" | "re" | "wg" | "fw" | "fwd" | "antwort"
        ) {
            break;
        }
        reply = true;
        s = s[cut + 1..].trim_start();
    }
    (s.to_lowercase(), reply)
}

struct Sets {
    parent: Vec<usize>,
}

impl Sets {
    fn find(&mut self, mut x: usize) -> usize {
        while self.parent[x] != x {
            self.parent[x] = self.parent[self.parent[x]];
            x = self.parent[x];
        }
        x
    }

    fn union(&mut self, a: usize, b: usize) {
        let (a, b) = (self.find(a), self.find(b));
        if a != b {
            self.parent[a.max(b)] = a.min(b);
        }
    }
}

/// Liefert zu jeder Zeile die Kennung ihrer Unterhaltung, in derselben Reihenfolge.
pub(crate) fn assign(rows: &[MsgRow]) -> Vec<String> {
    // Knoten 0..n sind die Zeilen, danach kommt je ein Knoten pro Message-ID.
    let mut sets = Sets {
        parent: (0..rows.len()).collect(),
    };
    let mut by_id: HashMap<String, usize> = HashMap::new();
    let mut node = |sets: &mut Sets, id: &str| -> usize {
        let key = id
            .trim_matches(|c| c == '<' || c == '>' || c == ' ')
            .to_lowercase();
        *by_id.entry(key).or_insert_with(|| {
            sets.parent.push(sets.parent.len());
            sets.parent.len() - 1
        })
    };
    for (i, row) in rows.iter().enumerate() {
        if !row.message_id.trim().is_empty() {
            let n = node(&mut sets, &row.message_id);
            sets.union(i, n);
        }
        for r in row.refs.split_whitespace() {
            let n = node(&mut sets, r);
            sets.union(i, n);
        }
    }
    // Antworten ohne Verweis: über den Betreff an die letzte frühere Mail hängen.
    let subjects: Vec<(String, bool)> = rows.iter().map(|r| base_subject(&r.subject)).collect();
    for (i, row) in rows.iter().enumerate() {
        let (subject, reply) = &subjects[i];
        if !reply || subject.is_empty() || !row.refs.trim().is_empty() {
            continue;
        }
        let earlier = rows
            .iter()
            .enumerate()
            .filter(|(j, other)| {
                *j != i
                    && other.account_id == row.account_id
                    && other.date <= row.date
                    && subjects[*j].0 == *subject
            })
            .max_by_key(|(_, other)| other.date)
            .map(|(j, _)| j);
        if let Some(j) = earlier {
            sets.union(i, j);
        }
    }
    // Die Kennung ist die kleinste Zeile der Gruppe: stabil, solange die Liste dieselbe ist.
    let mut smallest: HashMap<usize, i64> = HashMap::new();
    let roots: Vec<usize> = (0..rows.len()).map(|i| sets.find(i)).collect();
    for (i, root) in roots.iter().enumerate() {
        let id = rows[i].id;
        smallest
            .entry(*root)
            .and_modify(|v| *v = (*v).min(id))
            .or_insert(id);
    }
    roots
        .iter()
        .map(|root| format!("t{}", smallest[root]))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::FolderRole;

    fn row(id: i64, subject: &str, date: i64, message_id: &str, refs: &str) -> MsgRow {
        MsgRow {
            id,
            account_id: 1,
            folder_id: 1,
            uid: id as u32,
            subject: subject.into(),
            from_name: String::new(),
            from_email: String::new(),
            to_list: String::new(),
            date,
            preview: String::new(),
            seen: true,
            flagged: false,
            answered: false,
            has_attachments: false,
            is_newsletter: false,
            has_invite: false,
            is_invoice: false,
            keywords: String::new(),
            role: FolderRole::Inbox,
            message_id: message_id.into(),
            refs: refs.into(),
        }
    }

    #[test]
    fn replies_follow_their_references() {
        let rows = vec![
            row(1, "Angebot", 10, "a@x", ""),
            row(2, "AW: Angebot", 20, "b@x", "a@x"),
            // Betreff geändert, gehört trotzdem dazu.
            row(3, "Termin statt Angebot", 30, "c@x", "a@x b@x"),
            row(4, "Etwas anderes", 40, "d@x", ""),
        ];
        let t = assign(&rows);
        assert_eq!(t[0], t[1]);
        assert_eq!(t[1], t[2]);
        assert_ne!(t[0], t[3]);
    }

    #[test]
    fn same_subject_alone_is_not_a_thread() {
        // Zwei Rechnungen mit demselben Betreff sind zwei Vorgänge.
        let rows = vec![
            row(1, "Ihre Rechnung", 10, "a@x", ""),
            row(2, "Ihre Rechnung", 20, "b@x", ""),
        ];
        let t = assign(&rows);
        assert_ne!(t[0], t[1]);
    }

    #[test]
    fn siblings_meet_through_a_missing_parent() {
        // Die ursprüngliche Mail liegt nicht in der Liste (z. B. im Ordner „Gesendet“).
        let rows = vec![
            row(1, "Re: Wartung", 10, "b@x", "weg@x"),
            row(2, "Re: Wartung", 20, "c@x", "<weg@x>"),
        ];
        let t = assign(&rows);
        assert_eq!(t[0], t[1]);
    }

    #[test]
    fn reply_without_references_falls_back_to_subject() {
        let rows = vec![
            row(1, "Schlüsselübergabe", 10, "a@x", ""),
            row(2, "AW: Schlüsselübergabe", 20, "", ""),
            row(3, "AW: Ganz anderes Thema", 30, "", ""),
        ];
        let t = assign(&rows);
        assert_eq!(t[0], t[1]);
        assert_ne!(t[0], t[2]);
    }
}
