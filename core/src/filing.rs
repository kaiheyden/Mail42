//! Anhänge automatisch ablegen (Kai, 13.12.2026): in Google Drive, in einen Ordner auf dem Gerät oder beides.
//!
//! Grundsatz: „Unter der Haube viel können und obenrum schmal wirken.“ Möglichst keine Fragen, nichts geht
//! verloren:
//! 1. Dieselbe Datei (gleicher Inhalt) wird nie zweimal abgelegt.
//! 2. Bekannter Absender: derselbe Ordner wie beim letzten Mal, ohne KI.
//! 3. Sonst entscheidet die KI (ohne KI: Stichwörter). Unterordner (Projekt, Firma) legt sie selbst an.
//! 4. Nur eine neue Hauptkategorie braucht ein Ja. Bis dahin wartet die Datei, gesammelt als eine leise
//!    Zeile („2 neue Ordner vorgeschlagen“). Ein Nein legt sie unter „Sonstiges“ ab.
//! 5. Unsicher: „Sonstiges“.
//! 6. Verschiebt man eine Datei, merkt sich Mail42 das für den Absender.
//! Der Anhang bleibt immer auch in der Mail. Jede Ablage lässt sich rückgängig machen.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use chrono::{Local, TimeZone};
use rusqlite::params;
use sha2::{Digest, Sha256};

use crate::drive;
use crate::davstore;
use crate::engine::MailEngine;
use crate::error::{Mail42Error, Result};
use crate::model::MessageRow;
use crate::store::Store;
use crate::{format, mime, oauth};

pub(crate) const OTHER: &str = "Sonstiges";
/// Womit Mail42 anfängt (Kai hat den Vorschlag am 13.12.2026 so freigegeben).
pub(crate) const DEFAULT_CATEGORIES: [&str; 5] =
    ["Rechnungen", "Verträge & Versicherungen", "Steuer", "Gesundheit", OTHER];

const ON: &str = "filing.on";
const DRIVE_ON: &str = "filing.drive";
const LOCAL_ON: &str = "filing.local";
/// Eigene Cloud über WebDAV (Nextcloud, HiDrive …), Kai 28.12.2026.
const DAV_ON: &str = "filing.dav";
const LOCAL_PATH: &str = "filing.local_path";
const CATEGORIES: &str = "filing.categories";
/// Ab diesem Zeitpunkt (Unix-Sekunden) legt Mail42 neue Mails von selbst ab. Ältere nur über „Alte Anhänge ablegen“.
const SINCE: &str = "filing.since";
/// Laufender Durchgang durch das Postfach: „von|bis|gesamt“.
const SCAN: &str = "filing.scan";
/// Letztes Problem beim Ablegen (z. B. Drive abgemeldet), leer wenn alles gut ist.
const PROBLEM: &str = "filing.problem";
/// Bereich je Konto: `filing.area.<Konto-Id>`.
const AREA: &str = "filing.area.";

// ---------- Was die Oberflächen sehen ----------

#[derive(Debug, Clone, uniffi::Record)]
pub struct FilingSetup {
    /// Automatisch ablegen an/aus.
    pub enabled: bool,
    pub drive_on: bool,
    pub drive_connected: bool,
    /// Mit welchem Google-Konto Drive verbunden ist.
    pub drive_email: String,
    pub local_on: bool,
    /// Ordner auf dem Gerät. Auf Android eine Freigabe-Adresse (content://…), dann schreibt die App selbst.
    pub local_path: String,
    pub local_by_app: bool,
    /// Hauptordner, die es gibt bzw. die freigegeben sind.
    pub categories: Vec<String>,
    /// Eigene Cloud über WebDAV (Nextcloud, ownCloud, Strato HiDrive).
    pub dav_on: bool,
    pub dav_connected: bool,
    pub dav_url: String,
    pub dav_user: String,
    /// Entscheidet die KI mit (sonst Stichwörter).
    pub ai_ready: bool,
}

/// Eine vorgeschlagene neue Hauptkategorie mit den Dateien, die auf sie warten.
#[derive(Debug, Clone, uniffi::Record)]
pub struct FilingProposal {
    pub category: String,
    pub count: u32,
    pub examples: Vec<String>,
}

/// Eine abgelegte (oder wartende) Datei.
#[derive(Debug, Clone, uniffi::Record)]
pub struct FiledItem {
    pub id: i64,
    pub message_id: i64,
    /// Stelle unter den Anhängen der Mail (wie in `MessageDetail.attachments`).
    pub index: u32,
    pub name: String,
    pub original_name: String,
    /// „Rechnungen/Denfeld“
    pub folder: String,
    /// Für Menschen: „Drive › Rechnungen › Denfeld“.
    pub place: String,
    pub drive_link: String,
    pub local_path: String,
    /// done, wait, queue, plan, error, undone
    pub state: String,
    /// Warum dort: „Wie zuletzt bei diesem Absender“, „Von der KI eingeordnet“, …
    pub reason: String,
    pub sender: String,
    pub date_label: String,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct FilingOverview {
    pub setup: FilingSetup,
    /// So viele Dateien sind abgelegt.
    pub filed: u32,
    /// Warten auf das Hochladen (z. B. ohne Netz).
    pub queued: u32,
    pub waiting: Vec<FilingProposal>,
    /// Die eine leise Zeile für die Liste, leer wenn nichts zu tun ist.
    pub hint: String,
    pub recent: Vec<FiledItem>,
    pub problem: String,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct FilingGroup {
    pub folder: String,
    pub count: u32,
    pub examples: Vec<String>,
    /// Hauptordner, den es noch nicht gibt (wird mit „Ablegen“ angelegt).
    pub new_category: bool,
}

/// Vorschau für „Alte Anhänge ablegen“.
#[derive(Debug, Clone, uniffi::Record)]
pub struct FilingPlan {
    pub files: u32,
    /// Davon schon einmal abgelegt (gleicher Inhalt), die kommen nicht nochmal hoch.
    pub duplicates: u32,
    pub groups: Vec<FilingGroup>,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct FilingScan {
    /// Durchgesehene Mails mit Anhang.
    pub done: u32,
    pub total: u32,
    pub finished: bool,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct FilingStep {
    /// Neu eingeordnete Dateien.
    pub decided: u32,
    /// Hochgeladen bzw. gespeichert.
    pub filed: u32,
    /// Warten auf ein Ja zu einem neuen Ordner.
    pub waiting: u32,
    /// Es ist noch etwas zu tun: bald noch einmal aufrufen.
    pub more: bool,
    pub problem: String,
}

/// Ein Konto und der Ordner, in den seine Anhänge kommen (leer = direkt unter „Mail42“).
#[derive(Debug, Clone, uniffi::Record)]
pub struct FilingArea {
    pub account_id: i64,
    pub account_name: String,
    pub email: String,
    pub area: String,
}

/// Für Android: Dateien in den freigegebenen Ordner schreiben bzw. dort löschen.
#[derive(Debug, Clone, uniffi::Record)]
pub struct FilingLocalJob {
    pub id: i64,
    /// „write“ oder „delete“
    pub op: String,
    pub folder: String,
    pub name: String,
    /// Beim Verschieben: danach hier löschen. Leer sonst.
    pub old_folder: String,
    pub old_name: String,
    pub data: Vec<u8>,
}

// ---------- Speicher ----------

pub(crate) const SCHEMA: &str = "
CREATE TABLE IF NOT EXISTS filing (
    id INTEGER PRIMARY KEY,
    message_id INTEGER NOT NULL,
    att_index INTEGER NOT NULL,
    name TEXT NOT NULL,
    orig_name TEXT NOT NULL,
    mime TEXT NOT NULL DEFAULT '',
    folder TEXT NOT NULL,
    hash TEXT NOT NULL,
    size INTEGER NOT NULL DEFAULT 0,
    sender TEXT NOT NULL DEFAULT '',
    state TEXT NOT NULL,
    reason TEXT NOT NULL DEFAULT '',
    drive_id TEXT NOT NULL DEFAULT '',
    drive_state TEXT NOT NULL DEFAULT '',
    local_path TEXT NOT NULL DEFAULT '',
    local_state TEXT NOT NULL DEFAULT '',
    local_old TEXT NOT NULL DEFAULT '',
    tries INTEGER NOT NULL DEFAULT 0,
    error TEXT NOT NULL DEFAULT '',
    mail_date INTEGER NOT NULL DEFAULT 0,
    created INTEGER NOT NULL DEFAULT 0,
    UNIQUE(message_id, att_index)
);
CREATE INDEX IF NOT EXISTS filing_hash ON filing(hash);
CREATE INDEX IF NOT EXISTS filing_state ON filing(state);
CREATE TABLE IF NOT EXISTS filing_seen (message_id INTEGER PRIMARY KEY);
CREATE TABLE IF NOT EXISTS filing_learned (sender TEXT PRIMARY KEY, folder TEXT NOT NULL, by_hand INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS drive_folders (path TEXT PRIMARY KEY, id TEXT NOT NULL);
";

/// Der Ordner eines Kontos unter „Mail42“: eigener Wert, sonst der Name des Kontos in Mail42.
pub(crate) fn area_of(s: &Store, account_id: i64) -> String {
    if let Some(a) = s.setting(&format!("{AREA}{account_id}")).filter(|a| !a.trim().is_empty()) {
        return a;
    }
    let (label, name, email): (String, String, String) = s
        .conn
        .query_row("SELECT label, name, email FROM accounts WHERE id=?1", [account_id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
        .unwrap_or_default();
    let pick = [label, name, email].into_iter().map(|t| t.trim().to_string()).find(|t| !t.is_empty()).unwrap_or_default();
    pick.replace(['/', '\\'], " ").split_whitespace().collect::<Vec<_>>().join(" ")
}

pub(crate) fn place_in(s: &Store, message_id: i64, folder: &str) -> String {
    let account: Option<i64> = s
        .conn
        .query_row("SELECT f.account_id FROM messages m JOIN folders f ON f.id=m.folder_id WHERE m.id=?1", [message_id], |r| r.get(0))
        .ok();
    // Kai 28.12.2026: automatisch ein Ordner je Konto, benannt wie das Konto in Mail42.
    let area = account.map(|a| area_of(s, a)).unwrap_or_default();
    if area.trim().is_empty() {
        folder.to_string()
    } else if folder.is_empty() {
        area
    } else {
        format!("{area}/{folder}")
    }
}

/// Wo eine Datei in der eigenen Cloud liegt (Tabelle kam nach Stufe 13 dazu, daher hier angelegt).
fn dav_table(s: &Store) {
    let _ = s.conn.execute("CREATE TABLE IF NOT EXISTS filing_dav (id INTEGER PRIMARY KEY, url TEXT NOT NULL)", []);
}

fn dav_url(s: &Store, id: i64) -> String {
    dav_table(s);
    s.conn.query_row("SELECT url FROM filing_dav WHERE id=?1", [id], |r| r.get(0)).unwrap_or_default()
}

fn on(s: &Store, key: &str) -> bool {
    s.setting(key).as_deref() == Some("1")
}

pub(crate) fn categories(s: &Store) -> Vec<String> {
    match s.setting(CATEGORIES) {
        Some(c) if !c.trim().is_empty() => {
            let mut list: Vec<String> = c.lines().map(str::trim).filter(|l| !l.is_empty()).map(str::to_string).collect();
            if !list.iter().any(|c| c == OTHER) {
                list.push(OTHER.into());
            }
            list
        }
        _ => DEFAULT_CATEGORIES.iter().map(|c| c.to_string()).collect(),
    }
}

fn add_category(s: &Store, name: &str) -> Result<()> {
    let mut list = categories(s);
    if !list.iter().any(|c| c.eq_ignore_ascii_case(name)) {
        // „Sonstiges“ bleibt am Ende.
        let at = list.iter().position(|c| c == OTHER).unwrap_or(list.len());
        list.insert(at, name.to_string());
    }
    s.set_setting(CATEGORIES, &list.join("\n"))
}

fn top(folder: &str) -> &str {
    folder.split('/').next().unwrap_or(folder)
}

fn known_top(cats: &[String], folder: &str) -> Option<String> {
    let t = top(folder);
    cats.iter().find(|c| c.eq_ignore_ascii_case(t)).cloned()
}

/// Ordnernamen aus fremden Angaben (KI, Absender) sicher machen: höchstens zwei Ebenen, keine Sonderzeichen,
/// die Dateisysteme nicht mögen, Hauptordner in der Schreibweise der vorhandenen.
pub(crate) fn clean_folder(raw: &str, cats: &[String]) -> String {
    let parts: Vec<String> = raw
        .split(['/', '\\', '›', '>'])
        .map(clean_part)
        .filter(|p| !p.is_empty())
        .take(2)
        .collect();
    if parts.is_empty() {
        return OTHER.into();
    }
    let mut first = parts[0].clone();
    if let Some(c) = cats.iter().find(|c| c.eq_ignore_ascii_case(&first)) {
        first = c.clone();
    }
    match parts.get(1) {
        Some(sub) if !sub.eq_ignore_ascii_case(&first) => format!("{first}/{sub}"),
        _ => first,
    }
}

fn clean_part(p: &str) -> String {
    let t: String = p
        .chars()
        .map(|c| if matches!(c, ':' | '*' | '?' | '"' | '<' | '>' | '|') || c.is_control() { ' ' } else { c })
        .collect();
    let t = t.split_whitespace().collect::<Vec<_>>().join(" ");
    let t = t.trim_matches(|c: char| c == '.' || c == ' ').to_string();
    t.chars().take(40).collect::<String>().trim().to_string()
}

/// Dateiname im Ziel: „2026-12-13 Telekom Rechnung.pdf“. Datum der Mail vorne, damit es sortiert.
pub(crate) fn file_name(date: i64, sender: &str, original: &str) -> String {
    let original = original.rsplit(['/', '\\']).next().unwrap_or("Anhang");
    let (stem, ext) = match original.rsplit_once('.') {
        Some((s, e)) if !s.is_empty() && e.len() <= 5 && e.chars().all(|c| c.is_ascii_alphanumeric()) => (s, format!(".{}", e.to_lowercase())),
        _ => (original, String::new()),
    };
    let day = Local
        .timestamp_opt(date, 0)
        .single()
        .map(|d| d.format("%Y-%m-%d").to_string())
        .unwrap_or_default();
    let stem = clean_part(&stem.replace('_', " ")).chars().take(70).collect::<String>();
    let who = clean_part(sender).chars().take(30).collect::<String>();
    let who_in = !who.is_empty() && stem.to_lowercase().contains(&who.to_lowercase());
    let mut name = day;
    if !who.is_empty() && !who_in {
        name = format!("{name} {who}");
    }
    let stem = if stem.is_empty() { "Anhang".to_string() } else { stem };
    format!("{} {stem}{ext}", name.trim()).trim().to_string()
}

/// Was nicht in einen Ablageordner gehört: Kalender- und Kontaktdateien, Signaturen, winmail.dat,
/// Mini-Bilder (Logos), Webseiten.
pub(crate) fn worth_filing(name: &str, mime: &str, size: u64) -> bool {
    let lower = name.to_lowercase();
    let ext = lower.rsplit_once('.').map(|(_, e)| e).unwrap_or("");
    if matches!(ext, "ics" | "vcs" | "vcf" | "p7s" | "p7m" | "asc" | "sig" | "gpg" | "pgp" | "htm" | "html" | "eml" | "msg")
        || lower == "winmail.dat"
        || mime.starts_with("message/")
        || mime.contains("pgp-signature")
        || mime.contains("pkcs7-signature")
        || mime == "text/calendar"
        || mime == "text/vcard"
        || size == 0
    {
        return false;
    }
    let image = mime.starts_with("image/") || matches!(ext, "png" | "jpg" | "jpeg" | "gif" | "bmp" | "webp");
    !(image && size < 40 * 1024)
}

fn hash(data: &[u8]) -> String {
    let d = Sha256::digest(data);
    d.iter().take(16).map(|b| format!("{b:02x}")).collect()
}

/// Für die Liste: Mails, deren Anhang abgelegt ist, bekommen die kleine Wolke mit Haken.
pub(crate) fn mark_filed(s: &Store, rows: &mut [MessageRow]) {
    let ids: Vec<String> = rows.iter().filter(|r| r.has_attachments).map(|r| r.id.to_string()).collect();
    if ids.is_empty() {
        return;
    }
    let sql = format!(
        "SELECT DISTINCT f.message_id FROM filing f WHERE f.message_id IN ({}) AND (f.state='done'
         OR (f.state='dup' AND EXISTS(SELECT 1 FROM filing o WHERE o.hash=f.hash AND o.state='done')))",
        ids.join(",")
    );
    let Ok(mut st) = s.conn.prepare(&sql) else { return };
    let filed: HashSet<i64> = st
        .query_map([], |r| r.get(0))
        .map(|rows| rows.filter_map(|r| r.ok()).collect())
        .unwrap_or_default();
    for r in rows.iter_mut() {
        r.filed = filed.contains(&r.id);
    }
}

/// Ein Anhang, der eingeordnet werden soll.
struct Item {
    message_id: i64,
    index: u32,
    name: String,
    mime: String,
    size: u64,
    hash: String,
    sender_email: String,
    sender: String,
    subject: String,
    snippet: String,
    date: i64,
}

struct Placed {
    folder: String,
    reason: &'static str,
    dup: bool,
    /// Sicher genug, um den Absender zu lernen.
    learn: bool,
}

const WHY_DUP: &str = "Gleiche Datei schon abgelegt";
const WHY_LEARNED: &str = "Wie zuletzt bei diesem Absender";
const WHY_AI: &str = "Von der KI eingeordnet";
const WHY_WORDS: &str = "Nach Stichwörtern eingeordnet";
const WHY_UNSURE: &str = "Unsicher, darum unter Sonstiges";
const WHY_HAND: &str = "Von dir verschoben";
const WHY_NO: &str = "Neuer Ordner abgelehnt, darum unter Sonstiges";

fn freemail(email: &str) -> bool {
    let d = email.rsplit('@').next().unwrap_or("").to_lowercase();
    matches!(
        d.as_str(),
        "gmail.com" | "googlemail.com" | "gmx.de" | "gmx.net" | "web.de" | "t-online.de" | "outlook.com" | "outlook.de"
            | "hotmail.com" | "hotmail.de" | "live.de" | "live.com" | "yahoo.de" | "yahoo.com" | "icloud.com" | "me.com"
            | "freenet.de" | "posteo.de" | "mailbox.org" | "aol.com" | "aol.de" | "arcor.de"
    )
}

/// Ohne KI: Stichwörter in Dateiname, Betreff und Textanfang.
fn by_words(item: &Item) -> Option<String> {
    let hay = format!("{} {} {} {}", item.name, item.subject, item.snippet, item.sender).to_lowercase();
    let any = |words: &[&str]| words.iter().any(|w| hay.contains(w));
    if any(&["finanzamt", "steuerbescheid", "elster", "lohnsteuer", "umsatzsteuer-vor", "steuererklärung", "steuerberater"]) {
        return Some("Steuer".into());
    }
    if any(&["arzt", "praxis", "befund", "krankenkasse", "rezept", "labor", "klinik", "krankenhaus", "zahnarzt", "physiotherap", "aok", "barmer", "techniker krankenkasse", "dak-", "arbeitsunfähig", "heilpraktik"]) {
        return Some("Gesundheit".into());
    }
    if any(&["rechnung", "invoice", "faktura", "beleg", "quittung", "receipt", "gutschrift", "zahlungserinnerung", "mahnung"]) {
        let who = clean_part(&item.sender);
        return Some(if who.is_empty() { "Rechnungen".into() } else { format!("Rechnungen/{who}") });
    }
    if any(&["vertrag", "versicherung", "police", "versicherungsschein", "kündigung", "agb", "vertragsbestätigung", "tarif"]) {
        return Some("Verträge & Versicherungen".into());
    }
    None
}

const AI_SYSTEM: &str = "Du ordnest E-Mail-Anhänge in Ablageordner ein (Google Drive bzw. Ordner auf dem Rechner). \
Antworte NUR mit einem JSON-Array, ein Eintrag je Datei: [{\"n\":1,\"ordner\":\"Rechnungen/Denfeld\",\"sicher\":true}]. \
Regeln: Höchstens zwei Ebenen, Hauptordner/Unterordner. Nimm als Hauptordner möglichst einen der vorhandenen. \
Unterordner frei und kurz: bei Rechnungen das Projekt oder der Kunde, wenn erkennbar, sonst die Firma, die sie stellt; \
sonst Firma, Person oder Thema. Nutze vorhandene Unterordner, wenn sie passen. \
Einen neuen Hauptordner nur, wenn keiner passt und es ein klares, wiederkehrendes Thema ist (z. B. Gesundheit, Auto, Haus, Projekte). \
Werbung, Newsletter-Bilder, Fotos ohne Bezug und Unklares: \"Sonstiges\". Wenn du nicht wirklich sicher bist: \"sicher\":false.";

impl MailEngine {
    fn scope(&self) -> String {
        self.store().scope()
    }

    pub(crate) fn filing_ai_ready(&self) -> bool {
        self.settings().ai_enabled && self.ai_setup().ready
    }

    /// Die Anhänge der Mails lesen (bei Bedarf vom Server laden) und als Einträge liefern.
    /// Liefert außerdem die Mails, die fertig durchgesehen sind.
    fn collect(&self, ids: &[i64]) -> (Vec<Item>, Vec<i64>, Option<Mail42Error>) {
        let mut items = vec![];
        let mut done = vec![];
        for &id in ids {
            let (row, _account, raw) = match self.loaded_pub(id) {
                Ok(x) => x,
                Err(e @ Mail42Error::Connection(_)) => return (items, done, Some(e)),
                Err(_) => {
                    done.push(id);
                    continue;
                }
            };
            done.push(id);
            let sender = if row.from_name.trim().is_empty() || row.from_name.contains('@') || format::is_generic_name(&row.from_name) {
                format::name_from_email(&row.from_email)
            } else {
                row.from_name.clone()
            };
            let snippet: String = mime::parse(&raw)
                .as_ref()
                .and_then(|m| m.body_text(0).map(|t| t.into_owned()))
                .unwrap_or_default()
                .split_whitespace()
                .collect::<Vec<_>>()
                .join(" ")
                .chars()
                .take(300)
                .collect();
            for a in mime::overview_attachments(&raw) {
                if !worth_filing(&a.name, &a.mime_type, a.size) {
                    continue;
                }
                let Some((_, data)) = mime::attachment(&raw, a.index) else { continue };
                items.push(Item {
                    message_id: id,
                    index: a.index as u32,
                    name: a.name.rsplit(['/', '\\']).next().unwrap_or("Anhang").to_string(),
                    mime: a.mime_type.clone(),
                    size: a.size,
                    hash: hash(&data),
                    sender_email: row.from_email.to_lowercase(),
                    sender: sender.clone(),
                    subject: row.subject.clone(),
                    snippet: snippet.clone(),
                    date: row.date,
                });
            }
        }
        (items, done, None)
    }

    /// Wohin jede Datei gehört.
    fn place(&self, items: &[Item]) -> Vec<Placed> {
        let (cats, learned, known, subfolders) = {
            let s = self.store();
            let cats = categories(&s);
            let learned: HashMap<String, String> = s
                .conn
                .prepare("SELECT sender, folder FROM filing_learned")
                .and_then(|mut st| st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.collect())
                .unwrap_or_default();
            let known: HashMap<String, String> = s
                .conn
                .prepare("SELECT hash, folder FROM filing WHERE state IN ('done','queue','wait','plan') ORDER BY id")
                .and_then(|mut st| st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.collect())
                .unwrap_or_default();
            let subfolders: Vec<String> = s
                .conn
                .prepare("SELECT DISTINCT folder FROM filing WHERE state IN ('done','queue','plan') AND folder LIKE '%/%' ORDER BY folder LIMIT 200")
                .and_then(|mut st| st.query_map([], |r| r.get(0))?.collect())
                .unwrap_or_default();
            (cats, learned, known, subfolders)
        };
        let mut out: Vec<Option<Placed>> = Vec::with_capacity(items.len());
        let mut seen_now: HashMap<&str, usize> = HashMap::new();
        let mut ask: Vec<usize> = vec![];
        for (i, it) in items.iter().enumerate() {
            if let Some(folder) = known.get(&it.hash) {
                out.push(Some(Placed { folder: folder.clone(), reason: WHY_DUP, dup: true, learn: false }));
            } else if let Some(&first) = seen_now.get(it.hash.as_str()) {
                // Dieselbe Datei zweimal in diesem Durchgang: kommt an dieselbe Stelle, aber nur einmal hoch.
                let _ = first;
                out.push(None);
            } else if let Some(folder) = learned.get(&it.sender_email) {
                out.push(Some(Placed { folder: folder.clone(), reason: WHY_LEARNED, dup: false, learn: false }));
            } else {
                out.push(None);
                ask.push(i);
            }
            seen_now.entry(it.hash.as_str()).or_insert(i);
        }
        // KI für alles, was weder doppelt noch bekannt ist, in Paketen.
        let mut ai: HashMap<usize, (String, bool)> = HashMap::new();
        if !ask.is_empty() && self.filing_ai_ready() {
            for batch in ask.chunks(20) {
                let listing = batch
                    .iter()
                    .enumerate()
                    .map(|(n, &i)| {
                        let it = &items[i];
                        format!("{} | Von: {} <{}> | Betreff: {} | Datei: {} | Text: {}", n + 1, it.sender, it.sender_email, it.subject, it.name, it.snippet.chars().take(200).collect::<String>())
                    })
                    .collect::<Vec<_>>()
                    .join("\n");
                let user = format!(
                    "Vorhandene Hauptordner: {}\nVorhandene Unterordner: {}\n\nDateien:\n{listing}",
                    cats.join(", "),
                    if subfolders.is_empty() { "(noch keine)".into() } else { subfolders.join(", ") }
                );
                let Ok((answer, _)) = self.ask_provider(AI_SYSTEM, &user) else { break };
                for (n, folder, sure) in parse_answer(&answer) {
                    if let Some(&i) = batch.get(n.wrapping_sub(1)) {
                        ai.insert(i, (folder, sure));
                    }
                }
            }
        }
        for &i in &ask {
            let it = &items[i];
            let placed = match ai.get(&i) {
                Some((folder, true)) => {
                    let f = clean_folder(folder, &cats);
                    let other = top(&f) == OTHER;
                    Placed { folder: f, reason: if other { WHY_UNSURE } else { WHY_AI }, dup: false, learn: !other && !freemail(&it.sender_email) }
                }
                Some((_, false)) => Placed { folder: OTHER.into(), reason: WHY_UNSURE, dup: false, learn: false },
                None => match by_words(it) {
                    Some(f) => {
                        let f = clean_folder(&f, &cats);
                        Placed { folder: f, reason: WHY_WORDS, dup: false, learn: !freemail(&it.sender_email) }
                    }
                    None => Placed { folder: OTHER.into(), reason: WHY_UNSURE, dup: false, learn: false },
                },
            };
            out[i] = Some(placed);
        }
        // Doppelte innerhalb des Durchgangs: an die Stelle der ersten.
        let mut result: Vec<Placed> = Vec::with_capacity(items.len());
        for (i, p) in out.into_iter().enumerate() {
            match p {
                Some(p) => result.push(p),
                None => {
                    let first = seen_now[items[i].hash.as_str()];
                    let folder = result.get(first).map(|p: &Placed| p.folder.clone()).unwrap_or_else(|| OTHER.into());
                    result.push(Placed { folder, reason: WHY_DUP, dup: true, learn: false });
                }
            }
        }
        result
    }

    /// Einordnen und als Zeilen speichern. `plan` = nur Vorschau (alte Anhänge), sonst gleich in die Warteschlange.
    fn decide(&self, ids: &[i64], plan: bool) -> (u32, Option<Mail42Error>) {
        let (items, done, error) = self.collect(ids);
        let placed = self.place(&items);
        let now = Local::now().timestamp();
        let s = self.store();
        let cats = categories(&s);
        let mut n = 0;
        for (it, p) in items.iter().zip(placed.iter()) {
            let state = if p.dup {
                "dup"
            } else if plan {
                "plan"
            } else if known_top(&cats, &p.folder).is_some() {
                "queue"
            } else {
                "wait"
            };
            let name = file_name(it.date, &it.sender, &it.name);
            let inserted = s
                .conn
                .execute(
                    "INSERT OR IGNORE INTO filing(message_id, att_index, name, orig_name, mime, folder, hash, size, sender, state, reason, mail_date, created, tries)
                     VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14)",
                    // Doppelte aus einer Vorschau tragen tries=-1, damit „Verwerfen“ sie mit entfernt.
                    params![it.message_id, it.index, name, it.name, it.mime, p.folder, it.hash, it.size as i64, it.sender_email, state, p.reason, it.date, now, if plan && p.dup { -1 } else { 0 }],
                )
                .unwrap_or(0);
            n += inserted as u32;
            if p.learn && !plan && state == "queue" {
                let _ = s.conn.execute(
                    "INSERT INTO filing_learned(sender, folder, by_hand) VALUES(?1, ?2, 0)
                     ON CONFLICT(sender) DO UPDATE SET folder=excluded.folder WHERE by_hand=0",
                    params![it.sender_email, p.folder],
                );
            }
        }
        for id in done {
            let _ = s.conn.execute("INSERT OR IGNORE INTO filing_seen(message_id) VALUES(?1)", [id]);
        }
        (n, error)
    }

    /// Mails mit Anhang im Zeitraum, die noch nie durchgesehen wurden (keine gesendeten, Entwürfe, Spam, Papierkorb).
    fn unseen(&self, from: i64, to: i64, limit: u32) -> Vec<i64> {
        let s = self.store();
        s.conn
            .prepare(
                "SELECT m.id FROM messages m JOIN folders f ON f.id=m.folder_id LEFT JOIN filing_seen x ON x.message_id=m.id
                 WHERE m.has_attachments=1 AND m.expunge=0 AND x.message_id IS NULL
                 AND f.role NOT IN ('sent','drafts','trash','junk') AND m.date>=?1 AND m.date<=?2
                 ORDER BY m.date DESC LIMIT ?3",
            )
            .and_then(|mut st| st.query_map(params![from, to, limit], |r| r.get(0))?.collect())
            .unwrap_or_default()
    }

    fn count_unseen(&self, from: i64, to: i64) -> u32 {
        let s = self.store();
        s.conn
            .query_row(
                "SELECT COUNT(*) FROM messages m JOIN folders f ON f.id=m.folder_id LEFT JOIN filing_seen x ON x.message_id=m.id
                 WHERE m.has_attachments=1 AND m.expunge=0 AND x.message_id IS NULL
                 AND f.role NOT IN ('sent','drafts','trash','junk') AND m.date>=?1 AND m.date<=?2",
                params![from, to],
                |r| r.get::<_, i64>(0),
            )
            .unwrap_or(0)
            .max(0) as u32
    }

    /// Ein Eintrag aus der Warteschlange: hochladen bzw. speichern.
    fn store_one(&self, id: i64, drive: Option<&drive::Drive>, dav: Option<&davstore::Dav>) -> Result<()> {
        let (message_id, index, name, mime_type, folder, drive_id, local_state) = {
            let s = self.store();
            s.conn.query_row(
                "SELECT message_id, att_index, name, mime, folder, drive_id, local_state FROM filing WHERE id=?1",
                [id],
                |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?, r.get::<_, String>(2)?, r.get::<_, String>(3)?, r.get::<_, String>(4)?, r.get::<_, String>(5)?, r.get::<_, String>(6)?)),
            )?
        };
        let (_row, _account, raw) = self.loaded_pub(message_id)?;
        let (_, data) = mime::attachment(&raw, index as usize)
            .ok_or_else(|| Mail42Error::NotFound("Anhang nicht mehr in der Mail".into()))?;
        let folder = self.area_place(message_id, &folder);
        if let Some(d) = drive {
            if drive_id.is_empty() {
                let parent = drive::folder_id(d, &self.store, &folder)?;
                let new_id = match d.upload(&name, &mime_type, &data, &parent) {
                    Err(Mail42Error::NotFound(_)) => {
                        // Den Ordner hat jemand in Drive gelöscht: neu anlegen.
                        drive::forget_folders(&self.store);
                        let parent = drive::folder_id(d, &self.store, &folder)?;
                        d.upload(&name, &mime_type, &data, &parent)?
                    }
                    other => other?,
                };
                self.store().conn.execute(
                    "UPDATE filing SET drive_id=?2, drive_state='done' WHERE id=?1",
                    params![id, new_id],
                )?;
            }
        }
        if let Some(c) = dav {
            if dav_url(&self.store(), id).is_empty() {
                let url = c.upload(&folder, &name, &mime_type, &data)?;
                self.store().conn.execute("INSERT OR REPLACE INTO filing_dav(id, url) VALUES(?1, ?2)", params![id, url])?;
            }
        }
        let (local_on, base) = {
            let s = self.store();
            (on(&s, LOCAL_ON), s.setting(LOCAL_PATH).unwrap_or_default())
        };
        if local_on && !base.trim().is_empty() && local_state != "done" {
            if base.starts_with("content://") {
                // Android schreibt selbst in den freigegebenen Ordner (filing_local_jobs).
                self.store().conn.execute("UPDATE filing SET local_state='todo' WHERE id=?1", [id])?;
            } else {
                let path = write_local(Path::new(&base), &folder, &name, &data)?;
                self.store().conn.execute(
                    "UPDATE filing SET local_path=?2, local_state='done' WHERE id=?1",
                    params![id, path.to_string_lossy()],
                )?;
            }
        }
        let s = self.store();
        s.conn.execute("UPDATE filing SET state='done', error='' WHERE id=?1", [id])?;
        // Doppelte derselben Datei zeigen auf dieselbe Ablage.
        s.conn.execute(
            "UPDATE filing SET drive_id=(SELECT drive_id FROM filing WHERE id=?1), local_path=(SELECT local_path FROM filing WHERE id=?1)
             WHERE state='dup' AND hash=(SELECT hash FROM filing WHERE id=?1)",
            [id],
        )?;
        Ok(())
    }

    fn item(&self, s: &Store, id: i64) -> Result<FiledItem> {
        let drive_on = on(s, DRIVE_ON) && drive::connected(s);
        let local_on = on(s, LOCAL_ON);
        let cloud = dav_url(s, id);
        let dav_on = on(s, DAV_ON) && davstore::connected(s);
        let now = Local::now();
        s.conn
            .query_row(
                "SELECT id, message_id, att_index, name, orig_name, folder, drive_id, local_path, state, reason, sender, mail_date, local_state FROM filing WHERE id=?1",
                [id],
                |r| {
                    let folder: String = r.get(5)?;
                    let drive_id: String = r.get(6)?;
                    let local: String = r.get(7)?;
                    let local_state: String = r.get(12)?;
                    let crumbs = place_in(s, r.get::<_, i64>(1)?, &folder).replace('/', " › ");
                    let mut places = vec![];
                    if !drive_id.is_empty() || (drive_on && !local_on) {
                        places.push(format!("Drive › {}", crumbs));
                    }
                    if !local.is_empty() || local_state == "done" || (local_on && drive_id.is_empty()) {
                        places.push(format!("Ordner › {}", crumbs));
                    }
                    if !cloud.is_empty() || (dav_on && places.is_empty()) {
                        places.push(format!("Cloud › {}", crumbs));
                    }
                    if places.is_empty() {
                        places.push(crumbs);
                    }
                    Ok(FiledItem {
                        id: r.get(0)?,
                        message_id: r.get(1)?,
                        index: r.get::<_, i64>(2)? as u32,
                        name: r.get(3)?,
                        original_name: r.get(4)?,
                        folder,
                        place: places.join(" · "),
                        drive_link: drive::link(&drive_id),
                        local_path: local,
                        state: r.get(8)?,
                        reason: r.get(9)?,
                        sender: r.get(10)?,
                        date_label: format::list_date(r.get(11)?, now),
                    })
                },
            )
            .map_err(Into::into)
    }

    fn proposals(&self, s: &Store, state: &str) -> Vec<FilingProposal> {
        let cats = categories(s);
        let rows: Vec<(String, String)> = s
            .conn
            .prepare("SELECT folder, name FROM filing WHERE state=?1 ORDER BY id DESC")
            .and_then(|mut st| st.query_map([state], |r| Ok((r.get(0)?, r.get(1)?)))?.collect())
            .unwrap_or_default();
        let mut by: Vec<FilingProposal> = vec![];
        for (folder, name) in rows {
            let t = top(&folder).to_string();
            if known_top(&cats, &t).is_some() {
                continue;
            }
            match by.iter_mut().find(|p| p.category == t) {
                Some(p) => {
                    p.count += 1;
                    if p.examples.len() < 3 {
                        p.examples.push(name);
                    }
                }
                None => by.push(FilingProposal { category: t, count: 1, examples: vec![name] }),
            }
        }
        by
    }

    fn set_problem(&self, text: &str) {
        let s = self.store();
        let _ = if text.is_empty() { s.delete_setting(PROBLEM) } else { s.set_setting(PROBLEM, text) };
    }
}

fn parse_answer(answer: &str) -> Vec<(usize, String, bool)> {
    let start = answer.find('[');
    let end = answer.rfind(']');
    let (Some(a), Some(b)) = (start, end) else { return vec![] };
    if b <= a {
        return vec![];
    }
    let Ok(v) = serde_json::from_str::<serde_json::Value>(&answer[a..=b]) else { return vec![] };
    v.as_array()
        .map(|list| {
            list.iter()
                .filter_map(|e| {
                    let n = e["n"].as_u64().or_else(|| e["n"].as_str().and_then(|s| s.parse().ok()))? as usize;
                    let folder = e["ordner"].as_str()?.to_string();
                    let sure = e["sicher"].as_bool().unwrap_or(false);
                    Some((n, folder, sure))
                })
                .collect()
        })
        .unwrap_or_default()
}

/// In den Ordner auf dem Gerät schreiben. Gibt es dort schon eine andere Datei mit dem Namen, kommt „(2)“ dazu;
/// liegt dort schon genau diese Datei, bleibt es dabei.
pub(crate) fn write_local(base: &Path, folder: &str, name: &str, data: &[u8]) -> Result<PathBuf> {
    let dir = folder.split('/').filter(|p| !p.is_empty()).fold(base.to_path_buf(), |d, p| d.join(p));
    std::fs::create_dir_all(&dir).map_err(|e| Mail42Error::Storage(format!("Ordner „{}“ lässt sich nicht anlegen ({e})", dir.display())))?;
    let (stem, ext) = match name.rsplit_once('.') {
        Some((s, e)) => (s.to_string(), format!(".{e}")),
        None => (name.to_string(), String::new()),
    };
    for n in 1..1000 {
        let file = if n == 1 { dir.join(name) } else { dir.join(format!("{stem} ({n}){ext}")) };
        if file.exists() {
            if std::fs::read(&file).map(|d| d == data).unwrap_or(false) {
                return Ok(file);
            }
            continue;
        }
        std::fs::write(&file, data).map_err(|e| Mail42Error::Storage(format!("„{}“ lässt sich nicht speichern ({e})", file.display())))?;
        return Ok(file);
    }
    Err(Mail42Error::Storage("Zu viele gleichnamige Dateien".into()))
}

// ---------- Schnittstelle ----------

#[uniffi::export]
impl MailEngine {
    pub fn filing_setup(&self) -> FilingSetup {
        let ai_ready = self.filing_ai_ready();
        let s = self.store();
        let local_path = s.setting(LOCAL_PATH).unwrap_or_default();
        FilingSetup {
            enabled: on(&s, ON),
            drive_on: on(&s, DRIVE_ON),
            drive_connected: drive::connected(&s),
            drive_email: s.setting(drive::EMAIL_SETTING).unwrap_or_default(),
            local_on: on(&s, LOCAL_ON),
            local_by_app: local_path.starts_with("content://"),
            local_path,
            categories: categories(&s),
            ai_ready,
            dav_on: on(&s, DAV_ON),
            dav_connected: davstore::connected(&s),
            dav_url: s.setting(davstore::URL_SETTING).unwrap_or_default(),
            dav_user: s.setting(davstore::USER_SETTING).unwrap_or_default(),
        }
    }

    /// Ablage ein- oder umstellen. Beim ersten Einschalten zählen Mails ab gestern; ältere gehen über
    /// „Alte Anhänge ablegen“.
    pub fn set_filing(&self, enabled: bool, drive_on: bool, local_on: bool, local_path: String) -> Result<FilingSetup> {
        {
            let s = self.store();
            let flag = |b: bool| if b { "1" } else { "0" };
            if enabled && s.setting(SINCE).is_none() {
                let since = Local::now().timestamp() - 24 * 3600;
                s.set_setting(SINCE, &since.to_string())?;
                // Was davor lag, gilt als durchgesehen erst, wenn man es über den Durchgang ablegt.
            }
            s.set_setting(ON, flag(enabled))?;
            s.set_setting(DRIVE_ON, flag(drive_on))?;
            s.set_setting(LOCAL_ON, flag(local_on))?;
            s.set_setting(LOCAL_PATH, local_path.trim())?;
            if s.setting(CATEGORIES).is_none() {
                s.set_setting(CATEGORIES, &DEFAULT_CATEGORIES.join("\n"))?;
            }
        }
        self.set_problem("");
        Ok(self.filing_setup())
    }

    /// Eigene Cloud (WebDAV) verbinden: prüft Adresse, Benutzer und Passwort und legt „Mail42“ an.
    pub fn filing_dav_connect(&self, url: String, user: String, password: String) -> Result<FilingSetup> {
        let address = davstore::normalize(&url, &user);
        let dav = davstore::Dav::new(&address, &user, &password)?;
        dav.check()?;
        {
            let s = self.store();
            crate::secrets::set_password(&s, davstore::SECRET_ID, &password)?;
            s.set_setting(davstore::URL_SETTING, &address)?;
            s.set_setting(davstore::USER_SETTING, user.trim())?;
            s.set_setting(DAV_ON, "1")?;
            dav_table(&s);
        }
        self.set_problem("");
        Ok(self.filing_setup())
    }

    pub fn filing_dav_disconnect(&self) -> FilingSetup {
        {
            let s = self.store();
            crate::secrets::delete_password(&s, davstore::SECRET_ID);
            let _ = s.delete_setting(davstore::URL_SETTING);
            let _ = s.delete_setting(davstore::USER_SETTING);
            let _ = s.set_setting(DAV_ON, "0");
        }
        self.filing_setup()
    }

    pub fn set_filing_dav(&self, on: bool) -> Result<FilingSetup> {
        self.store().set_setting(DAV_ON, if on { "1" } else { "0" })?;
        Ok(self.filing_setup())
    }

    /// Google Drive verbinden: liefert die Seite, die die App im Browser öffnet. Danach `filing_drive_finish`.
    pub fn filing_drive_begin(&self) -> Result<String> {
        self.filing_drive_cancel();
        let app = oauth::client_app(&self.store(), crate::model::OAuthProvider::Google);
        let (url, pending) = oauth::begin(crate::model::OAuthProvider::Google, drive::endpoints(), app, "")?;
        *drive_pending().lock().unwrap() = Some(pending);
        Ok(url)
    }

    /// Wartet (bis zu fünf Minuten) auf die Anmeldung im Browser und legt den Ordner „Mail42“ an.
    pub fn filing_drive_finish(&self) -> Result<FilingSetup> {
        let pending = drive_pending()
            .lock()
            .unwrap()
            .take()
            .ok_or_else(|| Mail42Error::InvalidInput("Es läuft gerade keine Anmeldung.".into()))?;
        let tokens = oauth::finish(pending, std::time::Duration::from_secs(300))?;
        {
            let s = self.store();
            crate::secrets::set_password(&s, drive::SECRET_ID, tokens.refresh.as_deref().unwrap_or_default())?;
            s.set_setting(DRIVE_ON, "1")?;
        }
        drive::forget_folders(&self.store);
        drive::forget(&self.scope());
        let d = drive::Drive::open(&self.store, &self.scope())?;
        if let Ok(email) = d.email() {
            let _ = self.store().set_setting(drive::EMAIL_SETTING, &email);
        }
        drive::folder_id(&d, &self.store, "")?;
        self.set_problem("");
        Ok(self.filing_setup())
    }

    pub fn filing_drive_cancel(&self) {
        if let Some(p) = drive_pending().lock().unwrap().take() {
            p.cancelled.store(true, std::sync::atomic::Ordering::Relaxed);
        }
    }

    /// Drive trennen. Die abgelegten Dateien bleiben in Drive.
    pub fn filing_drive_disconnect(&self) -> FilingSetup {
        drive::disconnect(&self.store, &self.scope());
        let _ = self.store().set_setting(DRIVE_ON, "0");
        self.filing_setup()
    }

    /// Die eine leise Zeile für die Mail-Liste, leer wenn nichts zu tun ist.
    pub fn filing_hint(&self) -> String {
        let s = self.store();
        if !on(&s, ON) {
            return String::new();
        }
        if let Some(p) = s.setting(PROBLEM).filter(|p| !p.is_empty()) {
            return format!("Ablage: {p}");
        }
        let n = self.proposals(&s, "wait").len();
        match n {
            0 => String::new(),
            1 => "1 neuer Ablage-Ordner vorgeschlagen".into(),
            n => format!("{n} neue Ablage-Ordner vorgeschlagen"),
        }
    }

    pub fn filing_overview(&self) -> FilingOverview {
        let setup = self.filing_setup();
        let hint = self.filing_hint();
        let s = self.store();
        let count = |sql: &str| -> u32 { s.conn.query_row(sql, [], |r| r.get::<_, i64>(0)).unwrap_or(0).max(0) as u32 };
        let ids: Vec<i64> = s
            .conn
            .prepare("SELECT id FROM filing WHERE state IN ('done','error') ORDER BY id DESC LIMIT 30")
            .and_then(|mut st| st.query_map([], |r| r.get(0))?.collect())
            .unwrap_or_default();
        let recent = ids.into_iter().filter_map(|id| self.item(&s, id).ok()).collect();
        FilingOverview {
            filed: count("SELECT COUNT(*) FROM filing WHERE state='done'"),
            queued: count("SELECT COUNT(*) FROM filing WHERE state='queue'"),
            waiting: self.proposals(&s, "wait"),
            hint,
            recent,
            problem: s.setting(PROBLEM).unwrap_or_default(),
            setup,
        }
    }

    /// Im Hintergrund aufrufen (nach dem Abholen und ab und zu): neue Mails einordnen, Warteschlange abarbeiten.
    /// Höchstens `limit` Dateien hochladen. `more` = bald noch einmal aufrufen.
    pub fn filing_step(&self, limit: u32) -> FilingStep {
        let mut step = FilingStep { decided: 0, filed: 0, waiting: 0, more: false, problem: String::new() };
        let (enabled, since, drive_on, drive_ok, local_on, local_path) = {
            let s = self.store();
            (
                on(&s, ON),
                s.setting(SINCE).and_then(|v| v.parse::<i64>().ok()).unwrap_or(i64::MAX),
                on(&s, DRIVE_ON),
                drive::connected(&s),
                on(&s, LOCAL_ON),
                s.setting(LOCAL_PATH).unwrap_or_default(),
            )
        };
        if !enabled {
            return step;
        }
        let local_ok = local_on && !local_path.trim().is_empty();
        let use_drive = drive_on && drive_ok;
        let use_dav = {
            let s = self.store();
            on(&s, DAV_ON) && davstore::connected(&s)
        };
        if !use_drive && !local_ok && !use_dav {
            step.problem = if drive_on && !drive_ok {
                "Google Drive verbinden".into()
            } else {
                "Kein Ziel gewählt".into()
            };
            self.set_problem(&step.problem);
            return step;
        }
        // 1. Neue Mails einordnen.
        let ids = self.unseen(since, i64::MAX, 25);
        if !ids.is_empty() {
            let (n, error) = self.decide(&ids, false);
            step.decided = n;
            step.more = ids.len() == 25;
            if let Some(e) = error {
                step.problem = e.to_string();
                return step;
            }
        }
        // 2. Hochladen bzw. speichern.
        let queue: Vec<i64> = {
            let s = self.store();
            s.conn
                .prepare("SELECT id FROM filing WHERE state='queue' ORDER BY id LIMIT ?1")
                .and_then(|mut st| st.query_map([limit.max(1) + 1], |r| r.get(0))?.collect())
                .unwrap_or_default()
        };
        if queue.len() as u32 > limit {
            step.more = true;
        }
        let queue_empty = queue.is_empty();
        let drive = if use_drive && !queue_empty {
            match drive::Drive::open(&self.store, &self.scope()) {
                Ok(d) => Some(d),
                Err(e) => {
                    step.problem = match e {
                        Mail42Error::Authentication(_) | Mail42Error::InvalidInput(_) => "Google Drive neu verbinden".into(),
                        other => other.to_string(),
                    };
                    if !step.problem.contains("erreichbar") {
                        self.set_problem(&step.problem);
                    }
                    return step;
                }
            }
        } else {
            None
        };
        let dav = if use_dav && !queue_empty {
            match davstore::Dav::open(&self.store) {
                Ok(d) => Some(d),
                Err(e) => {
                    step.problem = e.to_string();
                    self.set_problem(&step.problem);
                    return step;
                }
            }
        } else {
            None
        };
        let mut drive = drive;
        let mut renewed = false;
        for id in queue.into_iter().take(limit as usize) {
            let mut result = self.store_one(id, drive.as_ref(), dav.as_ref());
            // Kai 28.12.2026: Lehnt Drive ab, erst mit frischem Schlüssel noch einmal versuchen. Nur wenn auch
            // das scheitert, ist die Anmeldung wirklich weg und Mail42 bittet ums neu Verbinden.
            if matches!(result, Err(Mail42Error::Authentication(_))) && drive.is_some() && !renewed {
                renewed = true;
                drive::forget(&self.scope());
                if let Ok(fresh) = drive::Drive::open(&self.store, &self.scope()) {
                    drive = Some(fresh);
                    result = self.store_one(id, drive.as_ref(), dav.as_ref());
                }
            }
            match result {
                Ok(()) => {
                    // Kai 28.12.2026: Klappt das Ablegen wieder, verschwindet ein alter Hinweis sofort.
                    if step.filed == 0 {
                        self.set_problem("");
                    }
                    step.filed += 1
                }
                Err(Mail42Error::Connection(e)) => {
                    // Ohne Netz: später noch einmal, nichts geht verloren.
                    step.problem = e;
                    step.more = false;
                    return step;
                }
                Err(Mail42Error::Authentication(e)) => {
                    drive::forget(&self.scope());
                    self.set_problem("Google Drive neu verbinden");
                    step.problem = e;
                    return step;
                }
                Err(e) => {
                    let s = self.store();
                    let _ = s.conn.execute(
                        "UPDATE filing SET tries=tries+1, error=?2, state=CASE WHEN tries+1>=3 THEN 'error' ELSE state END WHERE id=?1",
                        params![id, e.to_string()],
                    );
                }
            }
        }
        let s = self.store();
        step.waiting = s.conn.query_row("SELECT COUNT(*) FROM filing WHERE state='wait'", [], |r| r.get::<_, i64>(0)).unwrap_or(0) as u32;
        if step.problem.is_empty() {
            drop(s);
            self.set_problem("");
        }
        step
    }

    /// Was von den Anhängen dieser Mail abgelegt ist (für die Haken auf den Anhang-Kacheln).
    pub fn filing_for_message(&self, message_id: i64) -> Vec<FiledItem> {
        let s = self.store();
        let ids: Vec<i64> = s
            .conn
            .prepare("SELECT id FROM filing WHERE message_id=?1 AND state NOT IN ('undone','plan') ORDER BY att_index")
            .and_then(|mut st| st.query_map([message_id], |r| r.get(0))?.collect())
            .unwrap_or_default();
        ids.into_iter()
            .filter_map(|id| self.item(&s, id).ok())
            .map(|mut it| {
                if it.state == "dup" {
                    // Zeigt auf die erste Ablage derselben Datei.
                    let done: bool = s
                        .conn
                        .query_row(
                            "SELECT EXISTS(SELECT 1 FROM filing o WHERE o.hash=(SELECT hash FROM filing WHERE id=?1) AND o.state='done')",
                            [it.id],
                            |r| r.get(0),
                        )
                        .unwrap_or(false);
                    it.state = if done { "done".into() } else { "queue".into() };
                }
                it
            })
            .collect()
    }

    /// Ja oder Nein zu einer vorgeschlagenen neuen Hauptkategorie.
    pub fn filing_answer(&self, category: String, accept: bool) -> Result<FilingOverview> {
        {
            let s = self.store();
            let rows: Vec<(i64, String, String)> = s
                .conn
                .prepare("SELECT id, folder, sender FROM filing WHERE state='wait'")?
                .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
                .collect::<rusqlite::Result<_>>()?;
            if accept {
                add_category(&s, &category)?;
            }
            for (id, folder, sender) in rows.into_iter().filter(|(_, f, _)| top(f).eq_ignore_ascii_case(&category)) {
                if accept {
                    s.conn.execute("UPDATE filing SET state='queue' WHERE id=?1", [id])?;
                    if !freemail(&sender) {
                        s.conn.execute(
                            "INSERT INTO filing_learned(sender, folder, by_hand) VALUES(?1, ?2, 0) ON CONFLICT(sender) DO NOTHING",
                            params![sender, folder],
                        )?;
                    }
                } else {
                    s.conn.execute("UPDATE filing SET state='queue', folder=?2, reason=?3 WHERE id=?1", params![id, OTHER, WHY_NO])?;
                }
            }
            if !accept {
                // Absender, die dorthin gelernt waren, landen künftig unter „Sonstiges“.
                s.conn.execute(
                    "UPDATE filing_learned SET folder=?1 WHERE folder=?2 OR folder LIKE ?3",
                    params![OTHER, category, format!("{category}/%")],
                )?;
            }
        }
        Ok(self.filing_overview())
    }

    /// Alle Ordner, die Mail42 kennt (für „Verschieben nach …“).
    pub fn filing_folders(&self) -> Vec<String> {
        let s = self.store();
        let mut list = categories(&s);
        let subs: Vec<String> = s
            .conn
            .prepare("SELECT DISTINCT folder FROM filing WHERE state IN ('done','queue') AND folder LIKE '%/%'")
            .and_then(|mut st| st.query_map([], |r| r.get(0))?.collect())
            .unwrap_or_default();
        list.extend(subs);
        list.sort_by_key(|f| (top(f) == OTHER, f.to_lowercase()));
        list.dedup();
        list
    }

    /// Eine Datei an einen anderen Ort legen. Mail42 merkt sich das für den Absender.
    pub fn filing_move(&self, id: i64, folder: String) -> Result<FiledItem> {
        let (old_folder, name, sender, state, drive_id, local_path, hash) = {
            let s = self.store();
            s.conn.query_row(
                "SELECT folder, name, sender, state, drive_id, local_path, hash FROM filing WHERE id=?1",
                [id],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?, r.get::<_, String>(3)?, r.get::<_, String>(4)?, r.get::<_, String>(5)?, r.get::<_, String>(6)?)),
            )?
        };
        let message_id: i64 = self.store().conn.query_row("SELECT message_id FROM filing WHERE id=?1", [id], |r| r.get(0))?;
        let folder = {
            let s = self.store();
            let cats = categories(&s);
            let f = clean_folder(&folder, &cats);
            // Wer selbst einen neuen Hauptordner wählt, hat damit Ja gesagt.
            if known_top(&cats, &f).is_none() {
                add_category(&s, top(&f))?;
            }
            f
        };
        if folder != old_folder && state == "done" {
            if !drive_id.is_empty() {
                let d = drive::Drive::open(&self.store, &self.scope())?;
                let parent = drive::folder_id(&d, &self.store, &self.area_place(message_id, &folder))?;
                d.move_file(&drive_id, &parent)?;
            }
            let cloud = dav_url(&self.store(), id);
            if !cloud.is_empty() {
                let new = davstore::Dav::open(&self.store)?.move_to(&cloud, &self.area_place(message_id, &folder))?;
                self.store().conn.execute("UPDATE filing_dav SET url=?2 WHERE id=?1", params![id, new])?;
            }
            let base = self.store().setting(LOCAL_PATH).unwrap_or_default();
            if !local_path.is_empty() && !base.starts_with("content://") {
                let data = std::fs::read(&local_path).map_err(|e| Mail42Error::Storage(e.to_string()))?;
                let new = write_local(Path::new(&base), &self.area_place(message_id, &folder), &name, &data)?;
                if new != Path::new(&local_path) {
                    let _ = std::fs::remove_file(&local_path);
                }
                self.store().conn.execute("UPDATE filing SET local_path=?2 WHERE id=?1 OR (hash=?3 AND state IN ('done','dup'))", params![id, new.to_string_lossy(), hash])?;
            } else if base.starts_with("content://") {
                self.store().conn.execute(
                    "UPDATE filing SET local_state='todo', local_old=?2 WHERE id=?1",
                    params![id, format!("{}\n{name}", self.area_place(message_id, &old_folder))],
                )?;
            }
        }
        {
            let s = self.store();
            let new_state = if state == "wait" || state == "error" { "queue" } else { state.as_str() };
            s.conn.execute(
                "UPDATE filing SET folder=?2, reason=?3, state=?4, tries=0 WHERE id=?1",
                params![id, folder, WHY_HAND, new_state],
            )?;
            s.conn.execute("UPDATE filing SET folder=?2 WHERE state='dup' AND hash=?1", params![hash, folder])?;
            if !sender.is_empty() {
                s.conn.execute(
                    "INSERT INTO filing_learned(sender, folder, by_hand) VALUES(?1, ?2, 1)
                     ON CONFLICT(sender) DO UPDATE SET folder=excluded.folder, by_hand=1",
                    params![sender, folder],
                )?;
            }
        }
        let s = self.store();
        self.item(&s, id)
    }

    /// Ablage rückgängig: die Datei verschwindet aus Drive (Papierkorb) bzw. aus dem Ordner. In der Mail bleibt sie.
    pub fn filing_undo(&self, id: i64) -> Result<()> {
        let (hash, drive_id, local_path, folder, name) = {
            let s = self.store();
            s.conn.query_row(
                "SELECT hash, drive_id, local_path, folder, name FROM filing WHERE id=?1",
                [id],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?, r.get::<_, String>(3)?, r.get::<_, String>(4)?)),
            )?
        };
        let message_id: i64 = self.store().conn.query_row("SELECT message_id FROM filing WHERE id=?1", [id], |r| r.get(0))?;
        let folder = self.area_place(message_id, &folder);
        if !drive_id.is_empty() {
            let d = drive::Drive::open(&self.store, &self.scope())?;
            d.trash(&drive_id)?;
        }
        let cloud = dav_url(&self.store(), id);
        if !cloud.is_empty() {
            davstore::Dav::open(&self.store)?.delete(&cloud)?;
            self.store().conn.execute("DELETE FROM filing_dav WHERE id=?1", [id])?;
        }
        let base = self.store().setting(LOCAL_PATH).unwrap_or_default();
        let s = self.store();
        if base.starts_with("content://") {
            s.conn.execute(
                "UPDATE filing SET local_state='del', local_old=?2 WHERE id=?1 AND local_state='done'",
                params![id, format!("{folder}\n{name}")],
            )?;
        } else if !local_path.is_empty() {
            let _ = std::fs::remove_file(&local_path);
        }
        s.conn.execute(
            "UPDATE filing SET state='undone', drive_id='', local_path='' WHERE hash=?1 AND state IN ('done','dup','queue','wait','error')",
            [&hash],
        )?;
        Ok(())
    }

    // ----- Alte Anhänge ablegen (ganzes Postfach) -----

    /// Durchgang vorbereiten: wie viele Mails mit Anhang im Zeitraum noch nicht durchgesehen sind.
    pub fn filing_scan_start(&self, from: i64, to: i64) -> FilingScan {
        self.filing_scan_cancel();
        let total = self.count_unseen(from, to);
        let _ = self.store().set_setting(SCAN, &format!("{from}|{to}|{total}"));
        FilingScan { done: 0, total, finished: total == 0 }
    }

    /// Die nächsten `limit` Mails einordnen (nur Vorschau, noch nichts hochladen).
    pub fn filing_scan_step(&self, limit: u32) -> Result<FilingScan> {
        let scan = self.store().setting(SCAN).unwrap_or_default();
        let parts: Vec<i64> = scan.split('|').filter_map(|p| p.parse().ok()).collect();
        let [from, to, total] = parts[..] else {
            return Ok(FilingScan { done: 0, total: 0, finished: true });
        };
        let ids = self.unseen(from, to, limit.max(1));
        if !ids.is_empty() {
            let (_, error) = self.decide(&ids, true);
            if let Some(e) = error {
                return Err(e);
            }
        }
        let left = self.count_unseen(from, to);
        let total = total.max(0) as u32;
        Ok(FilingScan { done: total.saturating_sub(left), total, finished: left == 0 || ids.is_empty() })
    }

    /// Vorschau: so viele Dateien in diese Ordner.
    pub fn filing_scan_plan(&self) -> FilingPlan {
        let s = self.store();
        let cats = categories(&s);
        let rows: Vec<(String, String, String)> = s
            .conn
            .prepare("SELECT folder, name, state FROM filing WHERE state='plan' OR (state='dup' AND tries=-1) ORDER BY folder, mail_date DESC")
            .and_then(|mut st| st.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?.collect())
            .unwrap_or_default();
        let mut plan = FilingPlan { files: 0, duplicates: 0, groups: vec![] };
        for (folder, name, state) in rows {
            if state == "dup" {
                plan.duplicates += 1;
                continue;
            }
            plan.files += 1;
            match plan.groups.iter_mut().find(|g| g.folder == folder) {
                Some(g) => {
                    g.count += 1;
                    if g.examples.len() < 3 {
                        g.examples.push(name);
                    }
                }
                None => plan.groups.push(FilingGroup {
                    new_category: known_top(&cats, &folder).is_none(),
                    folder,
                    count: 1,
                    examples: vec![name],
                }),
            }
        }
        plan.groups.sort_by(|a, b| (top(&a.folder) == OTHER, b.count).cmp(&(top(&b.folder) == OTHER, a.count)));
        plan
    }

    /// Mit einem OK: alles aus der Vorschau ablegen (neue Hauptordner gelten damit als freigegeben).
    pub fn filing_scan_apply(&self) -> Result<FilingOverview> {
        {
            let s = self.store();
            let folders: Vec<String> = s
                .conn
                .prepare("SELECT DISTINCT folder FROM filing WHERE state='plan'")?
                .query_map([], |r| r.get(0))?
                .collect::<rusqlite::Result<_>>()?;
            let cats = categories(&s);
            for f in folders {
                if known_top(&cats, &f).is_none() {
                    add_category(&s, top(&f))?;
                }
            }
            s.conn.execute("UPDATE filing SET state='queue' WHERE state='plan'", [])?;
            s.conn.execute("UPDATE filing SET tries=0 WHERE state='dup' AND tries=-1", [])?;
            s.delete_setting(SCAN)?;
        }
        Ok(self.filing_overview())
    }

    /// Vorschau verwerfen: Die Mails gelten wieder als nicht durchgesehen.
    pub fn filing_scan_cancel(&self) {
        let s = self.store();
        let _ = s.conn.execute(
            "DELETE FROM filing_seen WHERE message_id IN (SELECT message_id FROM filing WHERE state='plan' OR (state='dup' AND tries=-1))",
            [],
        );
        let _ = s.conn.execute("DELETE FROM filing WHERE state='plan' OR (state='dup' AND tries=-1)", []);
        let _ = s.delete_setting(SCAN);
    }

    // ----- Android: freigegebener Ordner -----

    /// Was die App in den freigegebenen Ordner schreiben oder dort löschen soll.
    /// Kai 28.12.2026: Ablage getrennt nach Konten. Jedes Konto kann einen Bereich haben (z. B. „Klug“, „Privat“),
    /// dann liegt alles unter „Mail42 › Bereich › …“. Leer = wie bisher direkt unter „Mail42“.
    pub fn filing_areas(&self) -> Vec<FilingArea> {
        let s = self.store();
        s.accounts()
            .unwrap_or_default()
            .into_iter()
            .map(|a| FilingArea {
                area: area_of(&s, a.id),
                account_name: if a.label.trim().is_empty() { a.email.clone() } else { a.label.clone() },
                email: a.email,
                account_id: a.id,
            })
            .collect()
    }

    pub fn set_filing_area(&self, account_id: i64, area: String) -> Result<Vec<FilingArea>> {
        let clean: String = area.trim().replace(['/', '\\'], " ").split_whitespace().collect::<Vec<_>>().join(" ");
        {
            let s = self.store();
            if clean.is_empty() {
                s.delete_setting(&format!("{AREA}{account_id}"))?;
            } else {
                s.set_setting(&format!("{AREA}{account_id}"), &clean)?;
            }
        }
        Ok(self.filing_areas())
    }

    /// Wo eine Datei dieser Mail wirklich liegt: Bereich des Kontos davor.
    fn area_place(&self, message_id: i64, folder: &str) -> String {
        let s = self.store();
        place_in(&s, message_id, folder)
    }

    pub fn filing_local_jobs(&self, limit: u32) -> Vec<FilingLocalJob> {
        let rows: Vec<(i64, i64, i64, String, String, String, String)> = {
            let s = self.store();
            s.conn
                .prepare("SELECT id, message_id, att_index, folder, name, local_state, local_old FROM filing WHERE local_state IN ('todo','del') ORDER BY id LIMIT ?1")
                .and_then(|mut st| st.query_map([limit], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?)))?.collect())
                .unwrap_or_default()
        };
        let mut jobs = vec![];
        for (id, message_id, index, folder, name, state, old) in rows {
            let (old_folder, old_name) = old.split_once('\n').map(|(a, b)| (a.to_string(), b.to_string())).unwrap_or_default();
            if state == "del" {
                jobs.push(FilingLocalJob { id, op: "delete".into(), folder: old_folder, name: old_name, old_folder: String::new(), old_name: String::new(), data: vec![] });
                continue;
            }
            let Ok((_, _, raw)) = self.loaded_pub(message_id) else { continue };
            let Some((_, data)) = mime::attachment(&raw, index as usize) else { continue };
            let folder = self.area_place(message_id, &folder);
            jobs.push(FilingLocalJob { id, op: "write".into(), folder, name, old_folder, old_name, data });
        }
        jobs
    }

    /// Die App meldet: erledigt (`path` = wo es jetzt liegt) oder nicht.
    pub fn filing_local_done(&self, id: i64, ok: bool, path: String, error: String) {
        let s = self.store();
        let _ = if ok {
            s.conn.execute(
                "UPDATE filing SET local_state=CASE WHEN local_state='del' THEN '' ELSE 'done' END, local_old='', local_path=CASE WHEN local_state='del' THEN '' ELSE ?2 END WHERE id=?1",
                params![id, path],
            )
        } else {
            s.conn.execute("UPDATE filing SET local_state='error', error=?2 WHERE id=?1", params![id, error])
        };
    }
}

fn drive_pending() -> &'static Mutex<Option<oauth::Pending>> {
    static P: std::sync::OnceLock<Mutex<Option<oauth::Pending>>> = std::sync::OnceLock::new();
    P.get_or_init(|| Mutex::new(None))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{AccountKind, FolderRole, Security};
    use crate::store::NewMessage;
    use std::io::{Read, Write};
    use std::sync::Arc;

    /// Ein Drive im Kleinen: merkt sich Ordner und Dateien (Kennung → Name, Eltern, Inhalt, im Papierkorb).
    #[derive(Default)]
    struct FakeDrive {
        files: HashMap<String, (String, Vec<String>, Vec<u8>, bool)>,
        next: u32,
        uploads: u32,
    }

    fn fake_drive() -> (String, Arc<Mutex<FakeDrive>>) {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://127.0.0.1:{}", listener.local_addr().unwrap().port());
        let state = Arc::new(Mutex::new(FakeDrive::default()));
        let drive = state.clone();
        std::thread::spawn(move || loop {
            let Ok((mut stream, _)) = listener.accept() else { return };
            let mut buf = Vec::new();
            let mut chunk = [0u8; 65536];
            let (head, body) = loop {
                let n = stream.read(&mut chunk).unwrap_or(0);
                buf.extend_from_slice(&chunk[..n]);
                if let Some(end) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                    let head = String::from_utf8_lossy(&buf[..end]).to_string();
                    let len = head.lines().find_map(|l| l.to_lowercase().strip_prefix("content-length:").map(|v| v.trim().parse::<usize>().unwrap())).unwrap_or(0);
                    if buf.len() >= end + 4 + len || n == 0 {
                        break (head, buf[end + 4..].to_vec());
                    }
                } else if n == 0 {
                    break (String::new(), vec![]);
                }
            };
            let line = head.lines().next().unwrap_or("").to_string();
            let mut parts = line.split_whitespace();
            let method = parts.next().unwrap_or("").to_string();
            let target = parts.next().unwrap_or("").to_string();
            let (path, query) = target.split_once('?').unwrap_or((&target, ""));
            let q = |k: &str| query.split('&').find_map(|p| p.strip_prefix(&format!("{k}="))).unwrap_or("").to_string();
            let mut d = drive.lock().unwrap();
            let new_id = |d: &mut FakeDrive| {
                d.next += 1;
                format!("f{}", d.next)
            };
            let (code, reply) = if !head.contains("Authorization: Bearer tok") {
                (401, "{}".to_string())
            } else if path == "/drive/v3/about" {
                (200, r#"{"user":{"emailAddress":"kai@example.com"}}"#.into())
            } else if method == "POST" && path == "/drive/v3/files" {
                let v: serde_json::Value = serde_json::from_slice(&body).unwrap();
                let id = new_id(&mut d);
                let parents = v["parents"].as_array().map(|a| a.iter().map(|p| p.as_str().unwrap().to_string()).collect()).unwrap_or_default();
                d.files.insert(id.clone(), (v["name"].as_str().unwrap().into(), parents, vec![], false));
                (200, format!(r#"{{"id":"{id}"}}"#))
            } else if method == "POST" && path == "/upload/drive/v3/files" {
                let text = body.clone();
                let start = text.windows(4).position(|w| w == b"\r\n\r\n").unwrap() + 4;
                let meta_end = start + text[start..].windows(2).position(|w| w == b"\r\n").unwrap();
                let v: serde_json::Value = serde_json::from_slice(&text[start..meta_end]).unwrap();
                let data_start = meta_end + text[meta_end..].windows(4).position(|w| w == b"\r\n\r\n").unwrap() + 4;
                let data_end = text.len() - text.iter().rev().position(|_| false).unwrap_or(0);
                let tail = text[data_start..data_end].windows(4).rposition(|w| w == b"\r\n--").unwrap();
                let data = text[data_start..data_start + tail].to_vec();
                let id = new_id(&mut d);
                let parents = v["parents"].as_array().unwrap().iter().map(|p| p.as_str().unwrap().to_string()).collect();
                d.files.insert(id.clone(), (v["name"].as_str().unwrap().into(), parents, data, false));
                d.uploads += 1;
                (200, format!(r#"{{"id":"{id}"}}"#))
            } else if let Some(id) = path.strip_prefix("/drive/v3/files/") {
                match (method.as_str(), d.files.get_mut(id)) {
                    (_, None) => (404, "{}".into()),
                    ("GET", Some(f)) => (200, serde_json::json!({"id": id, "trashed": f.3, "parents": f.1}).to_string()),
                    ("PATCH", Some(f)) => {
                        if !q("addParents").is_empty() {
                            f.1 = vec![q("addParents")];
                        }
                        let v: serde_json::Value = serde_json::from_slice(&body).unwrap_or_default();
                        if v["trashed"].as_bool() == Some(true) {
                            f.3 = true;
                        }
                        (200, format!(r#"{{"id":"{id}"}}"#))
                    }
                    _ => (400, "{}".into()),
                }
            } else {
                (404, "{}".into())
            };
            drop(d);
            let _ = stream.write_all(format!("HTTP/1.1 {code} X\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{reply}", reply.len()).as_bytes());
        });
        (url, state)
    }

    /// KI zum Ausprobieren: Werkstatt-Rechnungen kommen in einen neuen Hauptordner „Auto“, alles andere ist unsicher.
    fn fake_ai() -> String {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://127.0.0.1:{}/v1", listener.local_addr().unwrap().port());
        std::thread::spawn(move || loop {
            let Ok((mut stream, _)) = listener.accept() else { return };
            let mut buf = Vec::new();
            let mut chunk = [0u8; 65536];
            loop {
                let n = stream.read(&mut chunk).unwrap_or(0);
                buf.extend_from_slice(&chunk[..n]);
                let text = String::from_utf8_lossy(&buf).to_string();
                if let Some(end) = text.find("\r\n\r\n") {
                    let len = text.lines().find_map(|l| l.to_lowercase().strip_prefix("content-length:").map(|v| v.trim().parse::<usize>().unwrap())).unwrap_or(0);
                    if buf.len() >= end + 4 + len { break; }
                }
                if n == 0 { break; }
            }
            let text = String::from_utf8_lossy(&buf).to_string();
            let body: serde_json::Value = serde_json::from_str(text.split("\r\n\r\n").nth(1).unwrap_or("{}")).unwrap_or_default();
            let user = body["messages"].as_array().and_then(|m| m.iter().rev().find(|m| m["role"] == "user")).and_then(|m| m["content"].as_str()).unwrap_or("").to_string();
            let answer: Vec<serde_json::Value> = user
                .lines()
                .filter_map(|l| {
                    let n: u64 = l.split(" | ").next()?.trim().parse().ok()?;
                    Some(if l.contains("Werkstatt") {
                        serde_json::json!({"n": n, "ordner": "Auto/Werkstatt Müller", "sicher": true})
                    } else if l.contains("Denfeld") {
                        serde_json::json!({"n": n, "ordner": "Rechnungen/Denfeld", "sicher": true})
                    } else {
                        serde_json::json!({"n": n, "ordner": "Sonstiges", "sicher": false})
                    })
                })
                .collect();
            let reply = serde_json::json!({"choices":[{"message":{"role":"assistant","content": serde_json::Value::Array(answer).to_string()}}]}).to_string();
            let _ = stream.write_all(format!("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{reply}", reply.len()).as_bytes());
        });
        url
    }

    fn mail(from: &str, subject: &str, files: &[(&str, &str, Vec<u8>)], days_ago: i64, uid: u32) -> (Vec<u8>, i64) {
        use base64::Engine as _;
        let date = Local::now() - chrono::Duration::days(days_ago) - chrono::Duration::minutes(uid as i64);
        let mut raw = format!(
            "From: {from}\r\nTo: kai@example.com\r\nSubject: {subject}\r\nDate: {}\r\nMessage-ID: <f{uid}@test>\r\nMIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary=\"XX\"\r\n\r\n--XX\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nAnbei die Unterlagen.\r\n",
            date.to_rfc2822()
        );
        for (name, mime, data) in files {
            raw.push_str(&format!(
                "--XX\r\nContent-Type: {mime}; name=\"{name}\"\r\nContent-Disposition: attachment; filename=\"{name}\"\r\nContent-Transfer-Encoding: base64\r\n\r\n{}\r\n",
                base64::engine::general_purpose::STANDARD.encode(data)
            ));
        }
        raw.push_str("--XX--\r\n");
        (raw.into_bytes(), date.timestamp())
    }

    fn pdf(seed: &str) -> Vec<u8> {
        format!("%PDF-1.4 {seed} ").repeat(200).into_bytes()
    }

    /// Kai 13.12.2026, alles in einem Ablauf: einordnen ohne Fragen, Doppeltes nur einmal, Logos ignoriert,
    /// neuer Hauptordner wartet auf ein Ja, gelernte Absender, Verschieben, Rückgängig, alte Anhänge mit Vorschau.
    #[test]
    fn files_attachments_to_drive_and_folder_with_few_questions() {
        let (e, dir) = crate::engine::tests::engine();
        let (api, drive) = fake_drive();
        let local = dir.path().join("Ablage");
        let mut ids = vec![];
        {
            let s = e.store();
            let acc = s.insert_account(AccountKind::Imap, "Klug", "kai@example.com", "#f80", "imap.example", 993, Security::Tls, "kai", "smtp.example", 465, Security::Tls).unwrap();
            let inbox = s.upsert_folder(acc, "INBOX", "Posteingang", FolderRole::Inbox, 0, "/").unwrap();
            let sent = s.upsert_folder(acc, "Sent", "Gesendet", FolderRole::Sent, 0, "/").unwrap();
            let logo = vec![7u8; 3000];
            let list: Vec<(i64, &str, &str, Vec<(&str, &str, Vec<u8>)>, i64)> = vec![
                (inbox, "Telekom <rechnung@telekom.example>", "Ihre Rechnung Dezember", vec![("RE_4711.pdf", "application/pdf", pdf("tel")), ("logo.png", "image/png", logo.clone())], 0),
                // Dieselbe Rechnung noch einmal (Erinnerung): darf nicht zweimal hochgeladen werden.
                (inbox, "Telekom <rechnung@telekom.example>", "Erinnerung", vec![("RE_4711.pdf", "application/pdf", pdf("tel"))], 0),
                (inbox, "Werkstatt Müller <info@werkstatt.example>", "Inspektion", vec![("Auftrag.pdf", "application/pdf", pdf("auto"))], 0),
                (inbox, "Frau Weber <weber@gmail.com>", "Fotos", vec![("bild.jpg", "image/jpeg", vec![9u8; 90_000])], 0),
                (inbox, "Kalender <cal@example.com>", "Einladung", vec![("invite.ics", "text/calendar", vec![1u8; 4000])], 0),
                (sent, "Kai <kai@example.com>", "Angebot", vec![("Angebot.pdf", "application/pdf", pdf("ang"))], 0),
                // Alt: nur über „Alte Anhänge ablegen“.
                (inbox, "Bauleitung <bau@denfeld.example>", "Denfeld Abschlag", vec![("Abschlag.pdf", "application/pdf", pdf("den"))], 100),
            ];
            for (i, (folder, from, subject, files, days)) in list.into_iter().enumerate() {
                let (raw, date) = mail(from, subject, &files, days, i as u32 + 1);
                let parsed = crate::mime::summarize(&raw, date);
                ids.push(s.insert_message(acc, folder, &NewMessage { uid: i as u32 + 1, parsed: &parsed, seen: true, flagged: false, answered: false, keywords: &[], raw: Some(&raw) }).unwrap());
            }
            s.set_setting(drive::API_SETTING, &api).unwrap();
            crate::secrets::set_password(&s, drive::SECRET_ID, "test:tok").unwrap();
        }
        // Ohne KI zuerst: Stichwörter.
        let setup = e.set_filing(true, true, true, local.to_string_lossy().into()).unwrap();
        assert!(setup.drive_connected && setup.enabled && !setup.local_by_app);
        assert_eq!(setup.categories.len(), 5);
        let step = e.filing_step(10);
        assert!(step.problem.is_empty(), "{}", step.problem);
        // Telekom-Rechnung, Doppelte, Werkstatt-Auftrag (Sonstiges ohne KI), Foto (Sonstiges). Kein Logo, keine ics,
        // nichts aus „Gesendet“, nichts Altes.
        let items: Vec<FiledItem> = ids.iter().flat_map(|&id| e.filing_for_message(id)).collect();
        let names: Vec<(String, String, String)> = items.iter().map(|i| (i.original_name.clone(), i.folder.clone(), i.state.clone())).collect();
        assert_eq!(items.len(), 4, "{names:?}");
        let tel = &e.filing_for_message(ids[0])[0];
        assert_eq!(tel.folder, "Rechnungen/Telekom");
        assert_eq!(tel.state, "done");
        assert!(tel.name.ends_with("Telekom RE 4711.pdf"), "{}", tel.name);
        assert!(tel.place.contains("Drive › Klug › Rechnungen › Telekom"), "{}", tel.place);
        assert!(tel.drive_link.starts_with("https://drive.google.com/file/d/"));
        assert!(local.join("Klug/Rechnungen/Telekom").join(&tel.name).exists());
        assert_eq!(e.filing_for_message(ids[1])[0].state, "done", "Doppelte zeigt auf die erste Ablage");
        assert_eq!(drive.lock().unwrap().uploads, 3, "Telekom, Werkstatt, Foto: die Doppelte nicht");
        {
            let d = drive.lock().unwrap();
            let folder_names: HashSet<String> = d.files.values().filter(|f| f.2.is_empty()).map(|f| f.0.clone()).collect();
            assert!(folder_names.contains("Mail42") && folder_names.contains("Rechnungen") && folder_names.contains("Telekom"), "{folder_names:?}");
            let up = d.files.values().find(|f| f.0 == tel.name).unwrap();
            assert_eq!(up.2, pdf("tel"), "Inhalt kommt unverändert an");
        }
        // Liste: Wolke mit Haken bei den Mails mit Ablage.
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        let filed: HashSet<i64> = rows.iter().filter(|r| r.filed).map(|r| r.id).collect();
        assert!(filed.contains(&ids[0]) && filed.contains(&ids[1]) && !filed.contains(&ids[4]), "{filed:?}");
        assert!(e.filing_hint().is_empty());

        // Gelernt: Die nächste Telekom-Mail ohne „Rechnung“ im Namen landet trotzdem dort.
        {
            let s = e.store();
            let acc = s.accounts().unwrap()[0].id;
            let inbox = s.upsert_folder(acc, "INBOX", "Posteingang", FolderRole::Inbox, 0, "/").unwrap();
            for (uid, from, subject, name, seed) in [(20, "Telekom <rechnung@telekom.example>", "Info", "Dokument.pdf", "tel2"), (21, "Werkstatt Müller <info@werkstatt.example>", "Rechnung Werkstatt", "Werkstatt.pdf", "auto2")] {
                let (raw, date) = mail(from, subject, &[(name, "application/pdf", pdf(seed))], 0, uid);
                let parsed = crate::mime::summarize(&raw, date);
                ids.push(s.insert_message(acc, inbox, &NewMessage { uid, parsed: &parsed, seen: true, flagged: false, answered: false, keywords: &[], raw: Some(&raw) }).unwrap());
            }
        }
        // Jetzt mit KI: Werkstatt → neuer Hauptordner „Auto“ → wartet auf ein Ja.
        let mut settings = e.settings();
        settings.ai_enabled = true;
        settings.ai_provider = crate::settings::AiProvider::Local;
        e.save_settings(settings).unwrap();
        e.set_ai_setup(fake_ai(), "test".into(), String::new(), String::new()).unwrap();
        let step = e.filing_step(10);
        assert_eq!(step.waiting, 1, "{step:?}");
        assert_eq!(e.filing_for_message(ids[7])[0].folder, "Rechnungen/Telekom");
        assert_eq!(e.filing_for_message(ids[7])[0].reason, WHY_LEARNED);
        let wait = &e.filing_for_message(ids[8])[0];
        assert_eq!((wait.folder.as_str(), wait.state.as_str()), ("Auto/Werkstatt Müller", "wait"));
        assert_eq!(e.filing_hint(), "1 neuer Ablage-Ordner vorgeschlagen");
        let over = e.filing_answer("Auto".into(), true).unwrap();
        assert!(over.setup.categories.contains(&"Auto".to_string()));
        assert_eq!(over.setup.categories.last().unwrap(), OTHER);
        e.filing_step(10);
        assert_eq!(e.filing_for_message(ids[8])[0].state, "done");
        assert!(e.filing_hint().is_empty());

        // Verschieben: Datei wandert in Drive und im Ordner, Absender wird gelernt.
        let auftrag = e.filing_for_message(ids[2])[0].clone();
        assert_eq!(auftrag.folder, OTHER);
        let moved = e.filing_move(auftrag.id, "Auto/Werkstatt Müller".into()).unwrap();
        assert_eq!(moved.reason, WHY_HAND);
        assert!(local.join("Klug/Auto/Werkstatt Müller").join(&moved.name).exists());
        assert!(!local.join("Klug").join(OTHER).join(&moved.name).exists());
        {
            let d = drive.lock().unwrap();
            let id = moved.drive_link.rsplit("/d/").next().unwrap().trim_end_matches("/view");
            let parent = &d.files[id].1[0];
            assert_eq!(d.files[parent].0, "Werkstatt Müller");
        }

        // Rückgängig: Datei in den Drive-Papierkorb und aus dem Ordner, Mail behält den Anhang.
        e.filing_undo(tel.id).unwrap();
        assert!(!local.join("Klug/Rechnungen/Telekom").join(&tel.name).exists());
        assert!(drive.lock().unwrap().files.values().any(|f| f.0 == tel.name && f.3));
        assert!(e.filing_for_message(ids[0]).is_empty());
        assert!(e.filing_for_message(ids[1]).is_empty(), "die Doppelte gleich mit");

        // Alte Anhänge: Vorschau, ein OK, ablegen.
        let scan = e.filing_scan_start(0, Local::now().timestamp());
        assert_eq!(scan.total, 1, "nur die alte Denfeld-Mail ist noch nicht durchgesehen");
        let scan = e.filing_scan_step(50).unwrap();
        assert!(scan.finished);
        let plan = e.filing_scan_plan();
        assert_eq!(plan.files, 1);
        assert_eq!(plan.groups[0].folder, "Rechnungen/Denfeld");
        assert!(!plan.groups[0].new_category);
        let uploads = drive.lock().unwrap().uploads;
        e.filing_scan_apply().unwrap();
        e.filing_step(10);
        assert_eq!(drive.lock().unwrap().uploads, uploads + 1);
        assert_eq!(e.filing_for_message(ids[6])[0].state, "done");
        let over = e.filing_overview();
        assert!(over.problem.is_empty() && over.queued == 0, "{over:?}");
    }

    #[test]
    fn names_folders_and_what_is_worth_filing() {
        let cats: Vec<String> = DEFAULT_CATEGORIES.iter().map(|c| c.to_string()).collect();
        assert_eq!(clean_folder("rechnungen / Denfeld: Bau?", &cats), "Rechnungen/Denfeld Bau");
        assert_eq!(clean_folder("a/b/c", &cats), "a/b");
        assert_eq!(clean_folder("  ", &cats), OTHER);
        assert_eq!(clean_folder("../..", &cats), OTHER);
        assert!(!worth_filing("invite.ics", "text/calendar", 5000));
        assert!(!worth_filing("logo.png", "image/png", 20_000));
        assert!(worth_filing("foto.jpg", "image/jpeg", 200_000));
        assert!(!worth_filing("winmail.dat", "application/ms-tnef", 200_000));
        let name = file_name(1_765_000_000, "Telekom", "RE_4711.PDF");
        assert!(name.ends_with(" Telekom RE 4711.pdf"), "{name}");
        assert!(file_name(1_765_000_000, "Telekom", "Telekom Rechnung.pdf").ends_with(" Telekom Rechnung.pdf"));
        assert_eq!(parse_answer("Hier: [{\"n\":2,\"ordner\":\"Steuer\",\"sicher\":true}]"), vec![(2, "Steuer".into(), true)]);
    }
}

#[cfg(test)]
mod demo_tests {
    /// Die Bildschirmfotos zeigen das Beispielkonto: Dessen Rechnungen müssen sich ablegen lassen.
    #[test]
    fn demo_account_attachments_can_be_filed_locally() {
        let (e, dir) = crate::engine::tests::engine();
        e.add_demo_account().unwrap();
        let target = dir.path().join("ablage");
        e.set_filing(true, false, true, target.to_string_lossy().into()).unwrap();
        let scan = e.filing_scan_start(0, chrono::Local::now().timestamp() + 60);
        assert!(scan.total > 0);
        while !e.filing_scan_step(20).unwrap().finished {}
        let plan = e.filing_scan_plan();
        assert!(plan.files > 0, "{plan:?}");
        e.filing_scan_apply().unwrap();
        let step = e.filing_step(20);
        assert!(step.filed > 0, "{step:?}");
        let rows = e.messages("all-inboxes".into(), None).unwrap();
        assert!(rows.iter().any(|r| r.filed));
        println!("{:?}", e.filing_overview().recent.iter().map(|r| (r.name.clone(), r.place.clone())).collect::<Vec<_>>());
    }
}
