//! Adressbuch: Kontakte auf dem Gerät und von Servern (CardDAV), als vCard gelesen und geschrieben.

use rusqlite::{params, OptionalExtension};

use crate::calendar::{escape, fold, lines, unescape};
use crate::error::{Mail42Error, Result};
use crate::format;
use crate::model::Contact;
use crate::store::Store;

/// Ein Kontakt, wie er in einer vCard steht.
#[derive(Debug, Clone, Default, PartialEq)]
pub(crate) struct Card {
    pub uid: String,
    pub name: String,
    pub first_name: String,
    pub last_name: String,
    pub company: String,
    pub emails: Vec<String>,
    pub phones: Vec<String>,
    pub address: String,
    pub notes: String,
}

impl Card {
    /// Der Name für die Liste: voller Name, sonst Vor- und Nachname, Firma oder die Adresse.
    pub fn shown(&self) -> String {
        let full = format!("{} {}", self.first_name.trim(), self.last_name.trim());
        let first_email = self.emails.first().map(|e| e.as_str()).unwrap_or("");
        for candidate in [
            self.name.trim(),
            full.trim(),
            self.company.trim(),
            first_email,
        ] {
            if !candidate.is_empty() {
                return candidate.to_string();
            }
        }
        "(Ohne Namen)".to_string()
    }
}

/// Felder, die Mail42 selbst schreibt. Alles andere einer vCard bleibt beim Ändern erhalten.
const OWN: [&str; 12] = [
    "BEGIN", "END", "VERSION", "PRODID", "UID", "FN", "N", "ORG", "EMAIL", "TEL", "ADR", "NOTE",
];

fn split_parts(value: &str) -> Vec<String> {
    // Trennt an „;“, aber nicht an „\;“.
    let mut parts = vec![String::new()];
    let mut chars = value.chars();
    while let Some(c) = chars.next() {
        match c {
            '\\' => {
                let last = parts.last_mut().expect("nicht leer");
                last.push(c);
                if let Some(n) = chars.next() {
                    last.push(n);
                }
            }
            ';' => parts.push(String::new()),
            _ => parts.last_mut().expect("nicht leer").push(c),
        }
    }
    parts
        .iter()
        .map(|p| unescape(p).trim().to_string())
        .collect()
}

/// Liest alle vCards aus dem Text.
pub(crate) fn parse_vcards(text: &str) -> Vec<Card> {
    let mut out = vec![];
    let mut current: Option<Card> = None;
    for line in lines(text) {
        match (line.name.as_str(), line.value.to_ascii_uppercase().as_str()) {
            ("BEGIN", "VCARD") => {
                current = Some(Card::default());
                continue;
            }
            ("END", "VCARD") => {
                if let Some(card) = current.take() {
                    out.push(card);
                }
                continue;
            }
            _ => {}
        }
        let Some(card) = current.as_mut() else {
            continue;
        };
        match line.name.as_str() {
            "UID" => card.uid = line.value.trim().to_string(),
            "FN" => card.name = unescape(&line.value).trim().to_string(),
            "N" => {
                let parts = split_parts(&line.value);
                card.last_name = parts.first().cloned().unwrap_or_default();
                card.first_name = parts.get(1).cloned().unwrap_or_default();
            }
            "ORG" => {
                card.company = split_parts(&line.value)
                    .into_iter()
                    .find(|p| !p.is_empty())
                    .unwrap_or_default()
            }
            "EMAIL" => {
                let e = line.value.trim().to_lowercase();
                if !e.is_empty() && !card.emails.contains(&e) {
                    card.emails.push(e);
                }
            }
            "TEL" => {
                let t = line.value.trim().trim_start_matches("tel:").to_string();
                if !t.is_empty() && !card.phones.contains(&t) {
                    card.phones.push(t);
                }
            }
            "ADR" if card.address.is_empty() => {
                // Postfach; Zusatz; Straße; Ort; Region; PLZ; Land
                let p = split_parts(&line.value);
                let get = |i: usize| p.get(i).map(|s| s.as_str()).unwrap_or("");
                let city = format!("{} {}", get(5), get(3));
                card.address = [get(2), city.trim(), get(6)]
                    .into_iter()
                    .filter(|s| !s.is_empty())
                    .collect::<Vec<_>>()
                    .join("\n");
            }
            "NOTE" => card.notes = unescape(&line.value).trim().to_string(),
            _ => {}
        }
    }
    out
}

/// Schreibt den Kontakt als vCard 3.0. Felder aus `previous`, die Mail42 nicht kennt
/// (Foto, Geburtstag, Kategorien), bleiben erhalten.
pub(crate) fn write_vcard(card: &Card, previous: &str) -> String {
    let mut out = String::new();
    let put = |out: &mut String, line: String| fold(&line, out);
    put(&mut out, "BEGIN:VCARD".into());
    put(&mut out, "VERSION:3.0".into());
    put(&mut out, "PRODID:-//Mail42//Kontakte//DE".into());
    put(&mut out, format!("UID:{}", card.uid));
    put(&mut out, format!("FN:{}", escape(&card.shown())));
    put(
        &mut out,
        format!(
            "N:{};{};;;",
            escape(&card.last_name),
            escape(&card.first_name)
        ),
    );
    if !card.company.is_empty() {
        put(&mut out, format!("ORG:{}", escape(&card.company)));
    }
    for (i, e) in card.emails.iter().enumerate() {
        put(
            &mut out,
            format!(
                "EMAIL;TYPE=INTERNET{}:{e}",
                if i == 0 { ",PREF" } else { "" }
            ),
        );
    }
    for t in &card.phones {
        put(&mut out, format!("TEL:{t}"));
    }
    if !card.address.is_empty() {
        // Erste Zeile ist die Straße, die zweite „PLZ Ort“, die dritte das Land.
        let mut rows = card.address.lines().map(str::trim);
        let street = rows.next().unwrap_or("");
        let city_row = rows.next().unwrap_or("");
        let country = rows.next().unwrap_or("");
        let (zip, city) = match city_row.split_once(' ') {
            Some((z, c)) if z.chars().all(|ch| ch.is_ascii_digit()) => (z, c),
            _ => ("", city_row),
        };
        put(
            &mut out,
            format!(
                "ADR:;;{};{};;{};{}",
                escape(street),
                escape(city),
                escape(zip),
                escape(country)
            ),
        );
    }
    if !card.notes.is_empty() {
        put(&mut out, format!("NOTE:{}", escape(&card.notes)));
    }
    // Alles Unbekannte aus der bisherigen Karte unverändert übernehmen.
    let mut inside = false;
    let mut keep = false;
    for raw in previous.split('\n') {
        let raw = raw.strip_suffix('\r').unwrap_or(raw);
        if raw.starts_with(' ') || raw.starts_with('\t') {
            if keep {
                out.push_str(raw);
                out.push_str("\r\n");
            }
            continue;
        }
        let head = raw
            .split([':', ';'])
            .next()
            .unwrap_or("")
            .rsplit('.')
            .next()
            .unwrap_or("")
            .to_ascii_uppercase();
        if head == "BEGIN" {
            inside = true;
        }
        keep = inside && !raw.is_empty() && !OWN.contains(&head.as_str());
        if keep {
            out.push_str(raw);
            out.push_str("\r\n");
        }
        if head == "END" {
            inside = false;
        }
    }
    put(&mut out, "END:VCARD".into());
    out
}

// ---------- Speicher ----------

fn list_json(list: &[String]) -> String {
    serde_json::to_string(list).unwrap_or_else(|_| "[]".into())
}

fn list_from(json: &str) -> Vec<String> {
    serde_json::from_str(json).unwrap_or_default()
}

/// Ein gespeicherter Kontakt samt dem, was der Abgleich mit dem Server braucht.
#[derive(Debug, Clone, Default)]
pub(crate) struct Stored {
    pub id: i64,
    pub book_id: i64,
    pub card: Card,
    pub raw: String,
    pub href: String,
    pub etag: String,
    pub book_name: String,
}

const COLUMNS: &str =
    "k.id, k.book_id, k.uid, k.name, k.first_name, k.last_name, k.company, k.emails, k.phones,
     k.address, k.notes, k.raw, k.href, k.etag, b.name";

fn stored(r: &rusqlite::Row<'_>) -> rusqlite::Result<Stored> {
    Ok(Stored {
        id: r.get(0)?,
        book_id: r.get(1)?,
        card: Card {
            uid: r.get(2)?,
            name: r.get(3)?,
            first_name: r.get(4)?,
            last_name: r.get(5)?,
            company: r.get(6)?,
            emails: list_from(&r.get::<_, String>(7)?),
            phones: list_from(&r.get::<_, String>(8)?),
            address: r.get(9)?,
            notes: r.get(10)?,
        },
        raw: r.get(11)?,
        href: r.get(12)?,
        etag: r.get(13)?,
        book_name: r.get(14)?,
    })
}

/// Das eigene Adressbuch auf diesem Gerät. Wird beim ersten Gebrauch angelegt.
pub(crate) fn local_book(store: &Store) -> Result<i64> {
    let found: Option<i64> = store
        .conn
        .query_row(
            "SELECT id FROM address_books WHERE source_id=0 ORDER BY id LIMIT 1",
            [],
            |r| r.get(0),
        )
        .optional()?;
    match found {
        Some(id) => Ok(id),
        None => add_book(store, 0, "Auf diesem Gerät", ""),
    }
}

pub(crate) fn add_book(store: &Store, source_id: i64, name: &str, url: &str) -> Result<i64> {
    store.conn.execute(
        "INSERT INTO address_books (source_id, name, url) VALUES (?1, ?2, ?3)",
        params![source_id, name, url],
    )?;
    Ok(store.conn.last_insert_rowid())
}

pub(crate) fn is_remote(store: &Store, book_id: i64) -> bool {
    store
        .conn
        .query_row(
            "SELECT source_id FROM address_books WHERE id=?1",
            [book_id],
            |r| r.get::<_, i64>(0),
        )
        .map(|s| s != 0)
        .unwrap_or(false)
}

pub(crate) fn put(
    store: &Store,
    book_id: i64,
    card: &Card,
    raw: &str,
    href: &str,
    etag: &str,
    dirty: bool,
) -> Result<i64> {
    store.conn.execute(
        "INSERT INTO contacts (book_id, uid, name, first_name, last_name, company, emails, phones, address, notes,
                               raw, href, etag, dirty, deleted)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, 0)
         ON CONFLICT(book_id, uid) DO UPDATE SET
            name=excluded.name, first_name=excluded.first_name, last_name=excluded.last_name,
            company=excluded.company, emails=excluded.emails, phones=excluded.phones, address=excluded.address,
            notes=excluded.notes, raw=excluded.raw,
            href=CASE WHEN excluded.href='' THEN contacts.href ELSE excluded.href END,
            etag=excluded.etag, dirty=excluded.dirty, deleted=0",
        params![
            book_id,
            card.uid,
            card.shown(),
            card.first_name,
            card.last_name,
            card.company,
            list_json(&card.emails),
            list_json(&card.phones),
            card.address,
            card.notes,
            raw,
            href,
            etag,
            dirty
        ],
    )?;
    Ok(store.conn.query_row(
        "SELECT id FROM contacts WHERE book_id=?1 AND uid=?2",
        params![book_id, card.uid],
        |r| r.get(0),
    )?)
}

pub(crate) fn get(store: &Store, id: i64) -> Result<Stored> {
    store
        .conn
        .query_row(
            &format!("SELECT {COLUMNS} FROM contacts k JOIN address_books b ON b.id=k.book_id WHERE k.id=?1 AND k.deleted=0"),
            [id],
            stored,
        )
        .optional()?
        .ok_or_else(|| Mail42Error::NotFound("Diesen Kontakt gibt es nicht mehr.".into()))
}

fn all(store: &Store) -> Result<Vec<Stored>> {
    let mut st = store.conn.prepare(&format!(
        "SELECT {COLUMNS} FROM contacts k JOIN address_books b ON b.id=k.book_id WHERE k.deleted=0"
    ))?;
    let rows = st.query_map([], stored)?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

/// Sortierschlüssel: Nachname zuerst, wenn es einen gibt. Umlaute zählen wie ihr Grundbuchstabe.
fn sort_key(c: &Card) -> String {
    let base = if c.last_name.trim().is_empty() {
        c.shown()
    } else {
        format!("{} {}", c.last_name, c.first_name)
    };
    base.to_lowercase()
        .replace('ä', "a")
        .replace('ö', "o")
        .replace('ü', "u")
        .replace('ß', "ss")
}

fn view(st: &Stored) -> Contact {
    let c = &st.card;
    let name = c.shown();
    let key = sort_key(c);
    let letter = key
        .chars()
        .next()
        .filter(|ch| ch.is_alphabetic())
        .map(|ch| ch.to_uppercase().to_string())
        .unwrap_or_else(|| "#".into());
    let first_email = c.emails.first().cloned().unwrap_or_default();
    Contact {
        id: st.id,
        book_id: st.book_id,
        initials: format::initials(&name),
        avatar_color: format::avatar_color(if first_email.is_empty() {
            &name
        } else {
            &first_email
        }),
        subtitle: if !c.company.is_empty() && c.company != name {
            c.company.clone()
        } else {
            first_email
        },
        name,
        first_name: c.first_name.clone(),
        last_name: c.last_name.clone(),
        company: c.company.clone(),
        emails: c.emails.clone(),
        phones: c.phones.clone(),
        address: c.address.clone(),
        notes: c.notes.clone(),
        section: letter,
        book_name: st.book_name.clone(),
    }
}

fn matches(c: &Card, q: &str) -> bool {
    let hay = format!(
        "{} {} {} {} {} {}",
        c.shown(),
        c.first_name,
        c.last_name,
        c.company,
        c.emails.join(" "),
        c.phones.join(" ")
    )
    .to_lowercase();
    q.split_whitespace().all(|word| hay.contains(word))
}

/// Alle Kontakte, alphabetisch. Mit Suchtext nur die passenden (Name, Firma, Adresse, Telefon).
pub(crate) fn list(store: &Store, search: Option<&str>) -> Result<Vec<Contact>> {
    let q = search.unwrap_or("").trim().to_lowercase();
    let mut rows = all(store)?;
    if !q.is_empty() {
        rows.retain(|r| matches(&r.card, &q));
    }
    rows.sort_by_cached_key(|r| (sort_key(&r.card), r.id));
    Ok(rows.iter().map(view).collect())
}

pub(crate) fn contact(store: &Store, id: i64) -> Result<Contact> {
    Ok(view(&get(store, id)?))
}

/// Ein (noch nicht gespeicherter) Kontakt als vCard, z. B. zum Teilen als .vcf-Datei.
pub(crate) fn vcard_of(contact: &Contact) -> String {
    let mut card = Card {
        uid: new_uid(),
        first_name: contact.first_name.trim().to_string(),
        last_name: contact.last_name.trim().to_string(),
        company: contact.company.trim().to_string(),
        emails: clean(&contact.emails, true),
        phones: clean(&contact.phones, false),
        address: contact.address.trim().to_string(),
        notes: contact.notes.trim().to_string(),
        ..Card::default()
    };
    if card.first_name.is_empty() && card.last_name.is_empty() {
        let name = contact.name.trim();
        match name.rsplit_once(' ') {
            Some((first, last)) => {
                card.first_name = first.trim().to_string();
                card.last_name = last.trim().to_string();
            }
            None => card.first_name = name.to_string(),
        }
    }
    write_vcard(&card, "")
}

fn new_uid() -> String {
    let mut bytes = [0u8; 12];
    let _ = getrandom::getrandom(&mut bytes);
    bytes.iter().map(|b| format!("{b:02x}")).collect::<String>() + "@mail42"
}

fn clean(list: &[String], lower: bool) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    for item in list {
        let v = if lower {
            item.trim().to_lowercase()
        } else {
            item.trim().to_string()
        };
        if !v.is_empty() && !out.contains(&v) {
            out.push(v);
        }
    }
    out
}

/// Legt den Kontakt an (`id` 0) oder ändert ihn.
pub(crate) fn save(store: &Store, contact: &Contact) -> Result<i64> {
    let previous = if contact.id != 0 {
        Some(get(store, contact.id)?)
    } else {
        None
    };
    let emails = clean(&contact.emails, true);
    if let Some(bad) = emails.iter().find(|e| !e.contains('@') || e.contains(' ')) {
        return Err(Mail42Error::InvalidInput(format!(
            "„{bad}“ ist keine E-Mail-Adresse."
        )));
    }
    let mut card = Card {
        uid: previous
            .as_ref()
            .map(|p| p.card.uid.clone())
            .unwrap_or_else(new_uid),
        name: String::new(),
        first_name: contact.first_name.trim().to_string(),
        last_name: contact.last_name.trim().to_string(),
        company: contact.company.trim().to_string(),
        emails,
        phones: clean(&contact.phones, false),
        address: contact.address.replace("\r\n", "\n").trim().to_string(),
        notes: contact.notes.replace("\r\n", "\n").trim().to_string(),
    };
    if card.first_name.is_empty() && card.last_name.is_empty() {
        // Nur ein ganzer Name wurde eingegeben: am letzten Leerzeichen teilen.
        let name = contact.name.trim();
        match name.rsplit_once(' ') {
            Some((first, last)) => {
                card.first_name = first.trim().to_string();
                card.last_name = last.trim().to_string();
            }
            None => card.first_name = name.to_string(),
        }
    }
    if card.first_name.is_empty()
        && card.last_name.is_empty()
        && card.company.is_empty()
        && card.emails.is_empty()
    {
        return Err(Mail42Error::InvalidInput(
            "Der Kontakt braucht einen Namen, eine Firma oder eine E-Mail-Adresse.".into(),
        ));
    }
    let book_id = match &previous {
        Some(p) => p.book_id,
        None if contact.book_id != 0 => contact.book_id,
        None => default_book(store)?,
    };
    let raw = write_vcard(
        &card,
        previous.as_ref().map(|p| p.raw.as_str()).unwrap_or(""),
    );
    let (href, etag) = previous
        .as_ref()
        .map(|p| (p.href.clone(), p.etag.clone()))
        .unwrap_or_default();
    put(
        store,
        book_id,
        &card,
        &raw,
        &href,
        &etag,
        is_remote(store, book_id),
    )
}

/// Neue Kontakte landen im ersten Adressbuch vom Server, wenn es eins gibt, sonst auf dem Gerät.
fn default_book(store: &Store) -> Result<i64> {
    let remote: Option<i64> = store
        .conn
        .query_row(
            "SELECT id FROM address_books WHERE source_id<>0 ORDER BY id LIMIT 1",
            [],
            |r| r.get(0),
        )
        .optional()?;
    match remote {
        Some(id) => Ok(id),
        None => local_book(store),
    }
}

pub(crate) fn delete(store: &Store, id: i64) -> Result<()> {
    let st = get(store, id)?;
    if is_remote(store, st.book_id) && !st.href.is_empty() {
        store
            .conn
            .execute("UPDATE contacts SET deleted=1, dirty=1 WHERE id=?1", [id])?;
    } else {
        store
            .conn
            .execute("DELETE FROM contacts WHERE id=?1", [id])?;
    }
    Ok(())
}

/// Der Kontakt mit dieser Adresse, wenn es ihn gibt.
pub(crate) fn by_email(store: &Store, email: &str) -> Result<Option<Contact>> {
    let e = email.trim().to_lowercase();
    if e.is_empty() {
        return Ok(None);
    }
    Ok(all(store)?
        .iter()
        .find(|r| r.card.emails.contains(&e))
        .map(view))
}

/// Vorschläge beim Schreiben: Kontakte, deren Name, Firma oder Adresse zur Eingabe passt, als „Name <adresse>“.
pub(crate) fn suggest(store: &Store, query: &str, limit: usize) -> Result<Vec<String>> {
    let q = query.trim().to_lowercase();
    if q.is_empty() {
        return Ok(vec![]);
    }
    let mut rows = all(store)?;
    rows.retain(|r| !r.card.emails.is_empty() && matches(&r.card, &q));
    // Wer mit der Eingabe anfängt, steht vor dem, der sie nur irgendwo enthält.
    rows.sort_by_cached_key(|r| {
        let name = r.card.shown().to_lowercase();
        let starts = name.starts_with(&q)
            || r.card.last_name.to_lowercase().starts_with(&q)
            || r.card.emails.iter().any(|e| e.starts_with(&q));
        (!starts, sort_key(&r.card))
    });
    let mut out = vec![];
    for r in rows {
        let name = r.card.shown();
        // Passt die Eingabe auf eine bestimmte Adresse, dann diese, sonst die erste.
        let email = r
            .card
            .emails
            .iter()
            .find(|e| e.contains(&q))
            .unwrap_or(&r.card.emails[0]);
        let shown = if name == *email { "" } else { name.as_str() };
        out.push(crate::mime::display_addr(shown, email));
        if out.len() >= limit {
            break;
        }
    }
    Ok(out)
}

/// Beispielkontakte für das Demo-Postfach.
pub(crate) fn create_demo(store: &Store) -> Result<()> {
    let book = local_book(store)?;
    let list = [
        (
            "Thomas",
            "Weber",
            "Stadtwerke Nord",
            "t.weber@stadtwerke-nord.example",
            "+49 6101 555 0142",
            "Am Wasserturm 4\n61118 Bad Vilbel",
        ),
        (
            "Anna",
            "Schmidt",
            "Architekturbüro Schmidt",
            "anna.schmidt@schmidt-architekten.example",
            "+49 69 555 0177",
            "Lindenstraße 12\n60325 Frankfurt",
        ),
        (
            "Simone",
            "Bauer",
            "",
            "simone@mail42.example",
            "+49 6101 555 0101",
            "",
        ),
        (
            "Markus",
            "Öztürk",
            "Elektro Öztürk",
            "markus@elektro-oeztuerk.example",
            "+49 171 555 0190",
            "",
        ),
        (
            "Julia",
            "Becker",
            "Kita Nord",
            "leitung@kita-nord.example",
            "+49 6101 555 0123",
            "Parkweg 2\n61118 Bad Vilbel",
        ),
        (
            "Peter",
            "Hoffmann",
            "Autohaus Berger",
            "p.hoffmann@autohaus-berger.example",
            "+49 6101 555 0166",
            "",
        ),
        (
            "",
            "",
            "Großhandel Sicherheit",
            "bestellung@grosshandel-sicherheit.example",
            "+49 800 555 0100",
            "",
        ),
        (
            "Lena",
            "Zimmermann",
            "",
            "lena.zimmermann@posteo.example",
            "",
            "",
        ),
    ];
    for (n, (first, last, company, email, phone, address)) in list.into_iter().enumerate() {
        let card = Card {
            uid: format!("demo-{n}@mail42.example"),
            first_name: first.into(),
            last_name: last.into(),
            company: company.into(),
            emails: vec![email.into()],
            phones: if phone.is_empty() {
                vec![]
            } else {
                vec![phone.into()]
            },
            address: address.into(),
            ..Card::default()
        };
        let raw = write_vcard(&card, "");
        put(store, book, &card, &raw, "", "", false)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    const CARD: &str = "BEGIN:VCARD\r\nVERSION:3.0\r\nUID:abc\r\nFN:Dr. Anna Schmidt\r\nN:Schmidt;Anna;;Dr.;\r\n\
ORG:Architekturbüro Schmidt\\, Frankfurt;Planung\r\nitem1.EMAIL;TYPE=INTERNET:Anna@Example.org\r\n\
EMAIL:privat@example.org\r\nTEL;TYPE=CELL:+49 171 1234567\r\nADR;TYPE=WORK:;;Lindenstraße 12;Frankfurt;;60325;Deutschland\r\n\
BDAY:1980-05-04\r\nPHOTO;ENCODING=b:AAAA\r\n BBBB\r\nNOTE:Zeile eins\\nZeile zwei\r\nEND:VCARD\r\n";

    #[test]
    fn reads_a_vcard() {
        let cards = parse_vcards(CARD);
        let c = &cards[0];
        assert_eq!(c.name, "Dr. Anna Schmidt");
        assert_eq!(
            (c.first_name.as_str(), c.last_name.as_str()),
            ("Anna", "Schmidt")
        );
        assert_eq!(c.company, "Architekturbüro Schmidt, Frankfurt");
        assert_eq!(c.emails, vec!["anna@example.org", "privat@example.org"]);
        assert_eq!(c.phones, vec!["+49 171 1234567"]);
        assert_eq!(c.address, "Lindenstraße 12\n60325 Frankfurt\nDeutschland");
        assert_eq!(c.notes, "Zeile eins\nZeile zwei");
    }

    #[test]
    fn writing_keeps_unknown_fields() {
        let mut c = parse_vcards(CARD).remove(0);
        c.phones.push("+49 69 1".into());
        let text = write_vcard(&c, CARD);
        assert!(text.contains("BDAY:1980-05-04\r\n"));
        assert!(text.contains("PHOTO;ENCODING=b:AAAA\r\n BBBB\r\n"));
        assert_eq!(text.matches("BEGIN:VCARD").count(), 1);
        assert_eq!(text.matches("EMAIL").count(), 2);
        let mut back = parse_vcards(&text).remove(0);
        // Der volle Name wird aus Vor- und Nachname neu gebildet, wenn er leer ist; hier bleibt er.
        back.name = c.name.clone();
        assert_eq!(back, c);
    }

    #[test]
    fn save_list_search_and_suggest() {
        let store = Store::open_in_memory().unwrap();
        create_demo(&store).unwrap();
        let all = list(&store, None).unwrap();
        assert_eq!(all.len(), 8);
        assert_eq!(all[0].name, "Simone Bauer");
        assert_eq!(all[0].section, "B");
        let oz = all.iter().find(|c| c.last_name == "Öztürk").unwrap();
        assert_eq!(oz.section, "O", "Umlaute stehen bei ihrem Grundbuchstaben");
        assert_eq!(oz.subtitle, "Elektro Öztürk");
        assert_eq!(list(&store, Some("kita")).unwrap().len(), 1);
        assert_eq!(list(&store, Some("anna frankfurt")).unwrap().len(), 0);
        assert_eq!(list(&store, Some("anna schmidt")).unwrap().len(), 1);

        assert_eq!(
            suggest(&store, "web", 5).unwrap(),
            vec!["Thomas Weber <t.weber@stadtwerke-nord.example>"]
        );
        assert_eq!(
            suggest(&store, "bestell", 5).unwrap(),
            vec!["Großhandel Sicherheit <bestellung@grosshandel-sicherheit.example>"]
        );

        let mut new = Contact {
            id: 0,
            book_id: 0,
            name: "Karl Heinz Müller".into(),
            first_name: String::new(),
            last_name: String::new(),
            company: String::new(),
            emails: vec![" Karl@Example.org ".into(), "karl@example.org".into()],
            phones: vec![],
            address: String::new(),
            notes: String::new(),
            initials: String::new(),
            avatar_color: String::new(),
            subtitle: String::new(),
            section: String::new(),
            book_name: String::new(),
        };
        let id = save(&store, &new).unwrap();
        let saved = contact(&store, id).unwrap();
        assert_eq!(
            (saved.first_name.as_str(), saved.last_name.as_str()),
            ("Karl Heinz", "Müller")
        );
        assert_eq!(saved.emails, vec!["karl@example.org"]);
        assert_eq!(
            by_email(&store, "KARL@example.org").unwrap().unwrap().id,
            id
        );
        new.emails = vec!["kein mail".into()];
        assert!(save(&store, &new).is_err());
        let mut edit = saved.clone();
        edit.company = "Müller GmbH".into();
        assert_eq!(save(&store, &edit).unwrap(), id);
        assert_eq!(contact(&store, id).unwrap().company, "Müller GmbH");
        delete(&store, id).unwrap();
        assert!(contact(&store, id).is_err());
    }
}
