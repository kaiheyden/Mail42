//! Lokaler Speicher (SQLite). Alle Mails liegen offline auf dem Gerät.

use std::collections::HashMap;
use std::path::Path;

use rusqlite::{params, Connection, OptionalExtension, Row};

use crate::error::Result;
use crate::mime::Parsed;
use crate::model::{AccountKind, FolderRole, Security};

/// Kleine Teil-Indizes, angelegt nach den Datenbankstufen (sie brauchen Spalten aus späteren Stufen). Ohne eigene
/// Stufe, damit sich die Plattform-Zweige nicht in die Quere kommen.
const TEMPO_INDEXES: &str = r#"
-- Kleine Teil-Indizes für Startseite, Seitenleiste und Filter (Tempo, Kai 14.12.2026): Ungelesenes, Markiertes,
-- Einladungen, Rechnungen und Newsletter, neueste zuerst, ohne den ganzen Bestand durchzugehen.
CREATE INDEX IF NOT EXISTS messages_unseen_date ON messages(date DESC) WHERE seen=0;
CREATE INDEX IF NOT EXISTS messages_flagged_date ON messages(date DESC) WHERE flagged=1;
CREATE INDEX IF NOT EXISTS messages_invite_date ON messages(date DESC) WHERE has_invite=1;
CREATE INDEX IF NOT EXISTS messages_invoice_date ON messages(date DESC) WHERE is_invoice=1;
CREATE INDEX IF NOT EXISTS messages_unseen_folder ON messages(folder_id) WHERE seen=0 AND expunge=0;
"#;

const SCHEMA: &str = r#"
CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS accounts (
    id INTEGER PRIMARY KEY,
    kind TEXT NOT NULL,
    name TEXT NOT NULL,
    email TEXT NOT NULL,
    color TEXT NOT NULL,
    imap_host TEXT NOT NULL DEFAULT '',
    imap_port INTEGER NOT NULL DEFAULT 993,
    imap_security TEXT NOT NULL DEFAULT 'tls',
    username TEXT NOT NULL DEFAULT '',
    smtp_host TEXT NOT NULL DEFAULT '',
    smtp_port INTEGER NOT NULL DEFAULT 587,
    smtp_security TEXT NOT NULL DEFAULT 'starttls',
    last_sync INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS folders (
    id INTEGER PRIMARY KEY,
    account_id INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    path TEXT NOT NULL,
    name TEXT NOT NULL,
    role TEXT NOT NULL,
    depth INTEGER NOT NULL DEFAULT 0,
    uidvalidity INTEGER NOT NULL DEFAULT 0,
    UNIQUE(account_id, path)
);
CREATE TABLE IF NOT EXISTS messages (
    id INTEGER PRIMARY KEY,
    account_id INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    folder_id INTEGER NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
    uid INTEGER NOT NULL,
    message_id TEXT NOT NULL DEFAULT '',
    subject TEXT NOT NULL DEFAULT '',
    from_name TEXT NOT NULL DEFAULT '',
    from_email TEXT NOT NULL DEFAULT '',
    to_list TEXT NOT NULL DEFAULT '',
    date INTEGER NOT NULL DEFAULT 0,
    preview TEXT NOT NULL DEFAULT '',
    seen INTEGER NOT NULL DEFAULT 0,
    flagged INTEGER NOT NULL DEFAULT 0,
    answered INTEGER NOT NULL DEFAULT 0,
    has_attachments INTEGER NOT NULL DEFAULT 0,
    is_newsletter INTEGER NOT NULL DEFAULT 0,
    has_invite INTEGER NOT NULL DEFAULT 0,
    is_invoice INTEGER NOT NULL DEFAULT 0,
    keywords TEXT NOT NULL DEFAULT '',
    raw BLOB,
    UNIQUE(folder_id, uid)
);
CREATE INDEX IF NOT EXISTS messages_folder_date ON messages(folder_id, date DESC);
CREATE INDEX IF NOT EXISTS messages_date ON messages(date DESC);
CREATE TABLE IF NOT EXISTS pending_flags (
    message_id INTEGER PRIMARY KEY REFERENCES messages(id) ON DELETE CASCADE,
    seen INTEGER NOT NULL,
    flagged INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS dev_secrets (key TEXT PRIMARY KEY, value TEXT NOT NULL);
-- Mails, deren Inhalt das Vorladen im Hintergrund nicht holt (zu groß, auf dem Server weg). Ohne Stufe, damit
-- sich die Plattform-Zweige mit ihren Datenbankstufen nicht in die Quere kommen.
CREATE TABLE IF NOT EXISTS prefetch_skip (message_id INTEGER PRIMARY KEY);
"#;

pub(crate) struct Store {
    pub(crate) conn: Connection,
}

#[derive(Debug, Clone)]
pub(crate) struct AccountRow {
    pub id: i64,
    pub kind: AccountKind,
    pub name: String,
    pub email: String,
    pub color: String,
    pub imap_host: String,
    pub imap_port: u16,
    pub imap_security: Security,
    pub username: String,
    pub last_sync: i64,
    pub smtp_host: String,
    pub smtp_port: u16,
    pub smtp_security: Security,
    /// Anzeigename des Kontos („Google“, „Klug“). Leer = aus der Adresse ableiten.
    pub label: String,
    /// Pfad zu einem Logo-Bild, leer = keins.
    pub logo: String,
}

#[derive(Debug, Clone)]
#[allow(dead_code)]
pub(crate) struct FolderRow {
    pub id: i64,
    pub account_id: i64,
    pub path: String,
    pub name: String,
    pub role: FolderRole,
    pub depth: u32,
    pub uidvalidity: u32,
    /// Trennzeichen der Ordnerhierarchie auf dem Server.
    pub delim: String,
    pub unread: u32,
}

#[derive(Debug, Clone)]
#[allow(dead_code)]
pub(crate) struct MsgRow {
    pub id: i64,
    pub account_id: i64,
    pub folder_id: i64,
    pub uid: u32,
    pub subject: String,
    pub from_name: String,
    pub from_email: String,
    pub to_list: String,
    pub date: i64,
    pub preview: String,
    pub seen: bool,
    pub flagged: bool,
    pub answered: bool,
    pub has_attachments: bool,
    pub is_newsletter: bool,
    pub has_invite: bool,
    pub is_invoice: bool,
    pub keywords: String,
    pub role: FolderRole,
    /// Message-ID der Mail (kann leer sein).
    pub message_id: String,
    /// Message-IDs, auf die sie antwortet, mit Leerzeichen getrennt.
    pub refs: String,
}

/// (Nachrichten-ID, Ordnerpfad, UID, gelesen, markiert)
pub(crate) type PendingFlags = (i64, String, u32, bool, bool);
pub(crate) type PendingKeyword = (i64, String, u32, String, bool);

/// Eine Mail, die lokal schon verschoben ist und auf dem Server noch nachgezogen werden muss.
#[derive(Debug, Clone)]
pub(crate) struct PendingMove {
    pub id: i64,
    pub source_path: String,
    pub uid: u32,
    /// `None` = endgültig löschen.
    pub target_path: Option<String>,
    pub target_folder: i64,
}

/// Eine Mail, die in den Suchindex muss (aus [`Store::fts_todo`]).
pub(crate) struct FtsTodo {
    pub id: i64,
    pub subject: String,
    pub sender: String,
    pub preview: String,
    pub raw: Option<Vec<u8>>,
}

/// Ein fertiger Eintrag für den Suchindex (Text schon aus der Mail gezogen).
pub(crate) struct FtsEntry {
    pub id: i64,
    pub subject: String,
    pub sender: String,
    pub body: String,
    pub full: bool,
}

/// Text aus den Mails ziehen. Braucht keine Datenbank und läuft deshalb ohne Sperre.
pub(crate) fn fts_prepare(todo: Vec<FtsTodo>) -> Vec<FtsEntry> {
    todo.into_iter()
        .map(|t| {
            let full = t.raw.is_some();
            let body = match &t.raw {
                Some(r) => crate::mime::search_text(r),
                None => t.preview,
            };
            FtsEntry { id: t.id, subject: t.subject, sender: t.sender, body, full }
        })
        .collect()
}

pub(crate) struct NewMessage<'a> {
    pub uid: u32,
    pub parsed: &'a Parsed,
    pub seen: bool,
    pub flagged: bool,
    pub answered: bool,
    pub keywords: &'a [String],
    pub raw: Option<&'a [u8]>,
}

const MSG_COLS: &str = "m.id, m.account_id, m.folder_id, COALESCE(m.orig_uid, m.uid), m.subject, m.from_name, m.from_email, \
    m.to_list, m.date, m.preview, m.seen, m.flagged, m.answered, m.has_attachments, m.is_newsletter, \
    m.has_invite, m.is_invoice, m.keywords, f.role, m.message_id, m.refs";

fn msg_from_row(r: &Row<'_>) -> rusqlite::Result<MsgRow> {
    Ok(MsgRow {
        id: r.get(0)?,
        account_id: r.get(1)?,
        folder_id: r.get(2)?,
        uid: r.get(3)?,
        subject: r.get(4)?,
        from_name: r.get(5)?,
        from_email: r.get(6)?,
        to_list: r.get(7)?,
        date: r.get(8)?,
        preview: r.get(9)?,
        seen: r.get(10)?,
        flagged: r.get(11)?,
        answered: r.get(12)?,
        has_attachments: r.get(13)?,
        is_newsletter: r.get(14)?,
        has_invite: r.get(15)?,
        is_invoice: r.get(16)?,
        keywords: r.get(17)?,
        role: FolderRole::parse(&r.get::<_, String>(18)?),
        message_id: r.get(19)?,
        refs: r.get(20)?,
    })
}

fn account_from_row(r: &Row<'_>) -> rusqlite::Result<AccountRow> {
    Ok(AccountRow {
        id: r.get(0)?,
        kind: if r.get::<_, String>(1)? == "demo" {
            AccountKind::Demo
        } else {
            AccountKind::Imap
        },
        name: r.get(2)?,
        email: r.get(3)?,
        color: r.get(4)?,
        imap_host: r.get(5)?,
        imap_port: r.get(6)?,
        imap_security: Security::parse(&r.get::<_, String>(7)?),
        username: r.get(8)?,
        last_sync: r.get(9)?,
        smtp_host: r.get(10)?,
        smtp_port: r.get(11)?,
        smtp_security: Security::parse(&r.get::<_, String>(12)?),
        label: r.get(13)?,
        logo: r.get(14)?,
    })
}

/// Filter für die Nachrichtenliste.
pub(crate) enum MessageFilter {
    AllInboxes,
    Unread,
    Flagged,
    Folder(i64),
    AccountInbox(i64),
    Invites,
    Invoices,
    Newsletters,
    Ids(Vec<i64>),
    Everything,
    /// Wirklich alles, auch Papierkorb und Spam (Suche „Überall“ mit Papierkorb).
    EverythingWithTrash,
    /// Alles aus „Gesendet“.
    Sent,
    /// Alles aus „Entwürfe“, über alle Konten.
    Drafts,
    /// Mails mit dieser Kategorie (IMAP-Schlagwort).
    Category(String),
    /// Alles mit Anhang, außer Papierkorb und Spam.
    Attachments,
    /// Zurückgestellte Mails, die sonst nirgends auftauchen.
    Snoozed,
    /// Mails in einem Posteingang, die neuer sind als diese Nummer (für Regeln nach dem Abgleich).
    InboxAfter(i64),
}

/// Ein gespeicherter öffentlicher OpenPGP-Schlüssel.
#[derive(Debug, Clone)]
pub struct PgpKeyRow {
    pub fingerprint: String,
    pub user_id: String,
    pub emails: Vec<String>,
    pub armored: String,
    /// Gesetzt beim eigenen Schlüssel eines Kontos.
    pub account_id: Option<i64>,
}

impl Store {
    /// Kennung dieses Datenordners, damit sich mehrere im selben Programm nicht in die Quere kommen.
    pub fn scope(&self) -> String {
        self.conn.path().unwrap_or_default().to_string()
    }

    pub fn open(path: &Path) -> Result<Store> {
        let conn = Connection::open(path)?;
        Self::init(conn)
    }

    /// Ein Speicher nur im Arbeitsspeicher, für Tests.
    #[cfg(test)]
    pub fn open_in_memory() -> Result<Store> {
        Self::init(Connection::open_in_memory()?)
    }

    /// mmap_size: SQLite liest die Datei direkt aus dem Speicher. Ohne das wurde die Lese-Verbindung nach dem
    /// Aufbau des Suchindex etwa dreimal langsamer (perf::measure_reader_after_index, 16.12.2026).
    /// Eine zweite Verbindung zur selben Datei, nur zum Lesen (Liste, Mail, Seitenleiste). Mit WAL lesen
    /// Leser, während der Abgleich schreibt; so wartet die Liste nie auf den Abgleich (Kai, 14.12.2026).
    pub fn open_reader(path: &Path) -> Result<Store> {
        let conn = Connection::open(path)?;
        conn.execute_batch(
            "PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000; PRAGMA cache_size=-16000; PRAGMA temp_store=MEMORY; PRAGMA mmap_size=268435456;",
        )?;
        Ok(Store { conn })
    }

    fn init(conn: Connection) -> Result<Store> {
        conn.execute_batch(
            "PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA synchronous=NORMAL; PRAGMA busy_timeout=5000; PRAGMA cache_size=-16000; PRAGMA temp_store=MEMORY; PRAGMA mmap_size=268435456;",
        )?;
        conn.execute_batch(SCHEMA)?;
        Self::migrate(&conn)?;
        conn.execute_batch(TEMPO_INDEXES)?;
        // Mac 20.12.2026: Bei Kai war die WAL-Datei 758 MB groß. Sie schrumpft von selbst nie, auch wenn
        // ihr Inhalt längst in der Datenbank steht. Beim Start (noch kein Leser offen) einmal ganz
        // zurückschreiben und leeren; danach hält journal_size_limit sie bei höchstens 64 MB.
        conn.execute_batch("PRAGMA journal_size_limit=67108864;")?;
        let _ = conn.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |_| Ok(()));
        Ok(Store { conn })
    }

    /// Bringt eine ältere Datenbank auf den aktuellen Stand. Jede Stufe läuft
    /// genau einmal und in einer Transaktion, damit nach einem Absturz nichts halb fertig ist.
    fn migrate(conn: &Connection) -> Result<()> {
        let version: i64 = conn.query_row("PRAGMA user_version", [], |r| r.get(0))?;
        if version < 1 {
            // Trennzeichen der Ordnerhierarchie („/“ oder „.“), für aufklappbare Unterordner.
            conn.execute_batch(
                "BEGIN;
                 ALTER TABLE folders ADD COLUMN delim TEXT NOT NULL DEFAULT '/';
                 PRAGMA user_version = 1;
                 COMMIT;",
            )?;
        }
        if version < 2 {
            // Verschieben und Löschen: Die Mail wandert lokal sofort, der Server folgt.
            // Bis dahin merken wir uns, wo sie auf dem Server noch liegt (orig_*).
            conn.execute_batch(
                "BEGIN;
                 ALTER TABLE messages ADD COLUMN orig_folder INTEGER;
                 ALTER TABLE messages ADD COLUMN orig_uid INTEGER;
                 ALTER TABLE messages ADD COLUMN expunge INTEGER NOT NULL DEFAULT 0;
                 ALTER TABLE messages ADD COLUMN moved_at INTEGER NOT NULL DEFAULT 0;
                 PRAGMA user_version = 2;
                 COMMIT;",
            )?;
        }
        if version < 3 {
            // Konten bekommen einen eigenen Anzeigenamen („Google“, „Klug“) und ein Logo.
            conn.execute_batch(
                "BEGIN;
                 ALTER TABLE accounts ADD COLUMN label TEXT NOT NULL DEFAULT '';
                 ALTER TABLE accounts ADD COLUMN logo TEXT NOT NULL DEFAULT '';
                 PRAGMA user_version = 3;
                 COMMIT;",
            )?;
        }
        if version < 4 {
            // Unterhaltungen: Wir merken uns, auf welche Mails eine Mail antwortet.
            conn.execute_batch(
                "BEGIN;
                 ALTER TABLE messages ADD COLUMN refs TEXT NOT NULL DEFAULT '';
                 PRAGMA user_version = 4;
                 COMMIT;",
            )?;
            // Für schon geladene Mails aus dem gespeicherten Original nachtragen.
            let known: Vec<(i64, Vec<u8>)> = {
                let mut st = conn.prepare("SELECT id, raw FROM messages WHERE raw IS NOT NULL")?;
                let rows = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
                rows.collect::<rusqlite::Result<_>>()?
            };
            let tx = conn.unchecked_transaction()?;
            for (id, raw) in known {
                if let Some(m) = crate::mime::parse(&raw) {
                    let refs = crate::mime::thread_refs(&m).join(" ");
                    if !refs.is_empty() {
                        tx.execute("UPDATE messages SET refs=?2 WHERE id=?1", params![id, refs])?;
                    }
                }
            }
            tx.commit()?;
        }
        if version < 5 {
            // Kalender und Kontakte, auf dem Gerät und von Servern (CalDAV, CardDAV).
            conn.execute_batch(
                "BEGIN;
                 CREATE TABLE IF NOT EXISTS dav_sources (
                     id INTEGER PRIMARY KEY,
                     name TEXT NOT NULL,
                     url TEXT NOT NULL,
                     username TEXT NOT NULL DEFAULT '',
                     account_id INTEGER NOT NULL DEFAULT 0,
                     last_sync INTEGER NOT NULL DEFAULT 0,
                     last_error TEXT NOT NULL DEFAULT ''
                 );
                 CREATE TABLE IF NOT EXISTS calendars (
                     id INTEGER PRIMARY KEY,
                     source_id INTEGER NOT NULL DEFAULT 0,
                     name TEXT NOT NULL,
                     color TEXT NOT NULL,
                     url TEXT NOT NULL DEFAULT '',
                     ctag TEXT NOT NULL DEFAULT '',
                     visible INTEGER NOT NULL DEFAULT 1
                 );
                 CREATE TABLE IF NOT EXISTS events (
                     id INTEGER PRIMARY KEY,
                     calendar_id INTEGER NOT NULL REFERENCES calendars(id) ON DELETE CASCADE,
                     uid TEXT NOT NULL,
                     title TEXT NOT NULL DEFAULT '',
                     start_ts INTEGER NOT NULL,
                     end_ts INTEGER NOT NULL,
                     all_day INTEGER NOT NULL DEFAULT 0,
                     location TEXT NOT NULL DEFAULT '',
                     notes TEXT NOT NULL DEFAULT '',
                     organizer_name TEXT NOT NULL DEFAULT '',
                     organizer_email TEXT NOT NULL DEFAULT '',
                     attendees TEXT NOT NULL DEFAULT '[]',
                     rrule TEXT NOT NULL DEFAULT '',
                     exdates TEXT NOT NULL DEFAULT '',
                     sequence INTEGER NOT NULL DEFAULT 0,
                     my_status TEXT NOT NULL DEFAULT '',
                     href TEXT NOT NULL DEFAULT '',
                     etag TEXT NOT NULL DEFAULT '',
                     dirty INTEGER NOT NULL DEFAULT 0,
                     deleted INTEGER NOT NULL DEFAULT 0,
                     raw TEXT NOT NULL DEFAULT '',
                     override_of TEXT NOT NULL DEFAULT '',
                     UNIQUE(calendar_id, uid)
                 );
                 CREATE INDEX IF NOT EXISTS events_by_time ON events(start_ts);
                 CREATE TABLE IF NOT EXISTS address_books (
                     id INTEGER PRIMARY KEY,
                     source_id INTEGER NOT NULL DEFAULT 0,
                     name TEXT NOT NULL,
                     url TEXT NOT NULL DEFAULT '',
                     ctag TEXT NOT NULL DEFAULT ''
                 );
                 CREATE TABLE IF NOT EXISTS contacts (
                     id INTEGER PRIMARY KEY,
                     book_id INTEGER NOT NULL REFERENCES address_books(id) ON DELETE CASCADE,
                     uid TEXT NOT NULL,
                     name TEXT NOT NULL DEFAULT '',
                     first_name TEXT NOT NULL DEFAULT '',
                     last_name TEXT NOT NULL DEFAULT '',
                     company TEXT NOT NULL DEFAULT '',
                     emails TEXT NOT NULL DEFAULT '[]',
                     phones TEXT NOT NULL DEFAULT '[]',
                     address TEXT NOT NULL DEFAULT '',
                     notes TEXT NOT NULL DEFAULT '',
                     raw TEXT NOT NULL DEFAULT '',
                     href TEXT NOT NULL DEFAULT '',
                     etag TEXT NOT NULL DEFAULT '',
                     dirty INTEGER NOT NULL DEFAULT 0,
                     deleted INTEGER NOT NULL DEFAULT 0,
                     UNIQUE(book_id, uid)
                 );
                 PRAGMA user_version = 5;
                 COMMIT;",
            )?;
        }
        if version < 6 {
            // Zurückgestellte Mails: bis zum Zeitpunkt aus allen Listen ausgeblendet.
            conn.execute_batch(
                "BEGIN;
                 CREATE TABLE IF NOT EXISTS snoozes (
                     message_id INTEGER PRIMARY KEY,
                     until INTEGER NOT NULL
                 );
                 PRAGMA user_version = 6;
                 COMMIT;",
            )?;
        }
        if version < 7 {
            // Kategorien und Bearbeitungsstand, die noch zum Server müssen.
            conn.execute_batch(
                "BEGIN;
                 CREATE TABLE IF NOT EXISTS pending_keywords (
                     message_id INTEGER NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
                     keyword TEXT NOT NULL,
                     put INTEGER NOT NULL,
                     PRIMARY KEY (message_id, keyword)
                 );
                 PRAGMA user_version = 7;
                 COMMIT;",
            )?;
        }
        if version < 8 {
            // OpenPGP: öffentliche Schlüssel (eigene und die von Kontakten). Geheime Schlüssel
            // liegen im Schlüsselbund, nicht hier.
            conn.execute_batch(
                "BEGIN;
                 CREATE TABLE IF NOT EXISTS pgp_keys (
                     fingerprint TEXT PRIMARY KEY,
                     user_id TEXT NOT NULL,
                     emails TEXT NOT NULL,
                     armored TEXT NOT NULL,
                     account_id INTEGER,
                     added INTEGER NOT NULL
                 );
                 PRAGMA user_version = 8;
                 COMMIT;",
            )?;
        }
        if version < 9 {
            // Erinnerungen an Termine: Minuten vor Beginn (-1 = keine) und welche schon gesehen wurden.
            // Die Tabelle der Termine wird in Schritt 5 nur angelegt, wenn sie fehlt: Die Spalte kann es
            // also schon geben, wenn die Versionsnummer einmal zurückgesetzt wurde.
            let has: i64 = conn.query_row(
                "SELECT COUNT(*) FROM pragma_table_info('events') WHERE name='reminder'",
                [],
                |r| r.get(0),
            )?;
            if has == 0 {
                conn.execute_batch(
                    "ALTER TABLE events ADD COLUMN reminder INTEGER NOT NULL DEFAULT -1;",
                )?;
            }
            conn.execute_batch(
                "BEGIN;
                 CREATE TABLE IF NOT EXISTS reminders_done (
                     event_id INTEGER NOT NULL,
                     start_ts INTEGER NOT NULL,
                     again_at INTEGER NOT NULL DEFAULT 0,
                     PRIMARY KEY (event_id, start_ts)
                 );
                 PRAGMA user_version = 9;
                 COMMIT;",
            )?;
            // Termine vom Server bringen ihre Erinnerung schon mit.
            let known: Vec<(i64, String)> = {
                let mut st =
                    conn.prepare("SELECT id, raw FROM events WHERE raw LIKE '%VALARM%'")?;
                let rows = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
                rows.collect::<rusqlite::Result<_>>()?
            };
            for (id, raw) in known {
                let found = crate::calendar::parse_ics(&raw)
                    .events
                    .iter()
                    .find(|e| e.recurrence_id.is_none())
                    .and_then(|e| e.reminder);
                if let Some(minutes) = found {
                    conn.execute(
                        "UPDATE events SET reminder=?2 WHERE id=?1",
                        rusqlite::params![id, minutes],
                    )?;
                }
            }
        }
        if version < 10 {
            // Terminfrage in einer Mail: was der Benutzer dazu entschieden hat (eingetragen oder abgewinkt).
            conn.execute_batch(
                "BEGIN;
                 CREATE TABLE IF NOT EXISTS event_hints (
                     message_id INTEGER PRIMARY KEY,
                     state TEXT NOT NULL,
                     event_id INTEGER NOT NULL DEFAULT 0
                 );
                 PRAGMA user_version = 10;
                 COMMIT;",
            )?;
        }
        if version < 11 {
            // Der Inhalt der Mails (oft Megabytes) wandert in eine eigene Tabelle. Er stand mitten in jeder
            // Zeile, und jede Liste musste sich durch ihn hindurchlesen: bei großen Postfächern minutenlang.
            conn.execute_batch(
                "BEGIN;
                 CREATE TABLE IF NOT EXISTS bodies (
                     message_id INTEGER PRIMARY KEY REFERENCES messages(id) ON DELETE CASCADE,
                     raw BLOB NOT NULL
                 );
                 INSERT OR REPLACE INTO bodies(message_id, raw) SELECT id, raw FROM messages WHERE raw IS NOT NULL;
                 UPDATE messages SET raw=NULL WHERE raw IS NOT NULL;
                 PRAGMA user_version = 11;
                 COMMIT;",
            )?;
        }
        if version < 12 {
            // Volltextsuche (Kai, 12.12.2026). Nur der Index wird gespeichert (contentless), der Text steht schon
            // in `bodies`. `fts_done` merkt, welche Mail drin ist und ob schon mit Inhalt (full=1) oder erst Kopf.
            conn.execute_batch(
                "BEGIN;
                 CREATE VIRTUAL TABLE IF NOT EXISTS mail_fts USING fts5(
                     subject, sender, body, content='', contentless_delete=1,
                     tokenize='unicode61 remove_diacritics 2'
                 );
                 CREATE TABLE IF NOT EXISTS fts_done (
                     message_id INTEGER PRIMARY KEY,
                     full INTEGER NOT NULL DEFAULT 0
                 );
                 PRAGMA user_version = 12;
                 COMMIT;",
            )?;
        }
        if version < 13 {
            // Anhänge automatisch ablegen (Kai, 13.12.2026): was wohin abgelegt ist, gelernte Absender, Drive-Ordner.
            conn.execute_batch(&format!("BEGIN; {} PRAGMA user_version = 13; COMMIT;", crate::filing::SCHEMA))?;
        }
        Ok(())
    }

    /// Ein Schritt beim Aufbau des Suchindex: höchstens `limit` Mails, neueste zuerst. Liefert, wie viele
    /// bearbeitet wurden (0 = fertig, bis neue Mails kommen).
    pub fn fts_step(&self, limit: u32) -> Result<u32> {
        let todo = self.fts_todo(limit)?;
        let entries = fts_prepare(todo);
        self.fts_write(&entries)
    }

    /// Welche Mails noch in den Suchindex gehören (neueste zuerst), mit allem, was dafür nötig ist.
    pub fn fts_todo(&self, limit: u32) -> Result<Vec<FtsTodo>> {
        let mut st = self.conn.prepare(
            "SELECT m.id, m.subject, m.from_name || ' ' || m.from_email || ' ' || m.to_list, m.preview, b.raw
             FROM messages m LEFT JOIN bodies b ON b.message_id=m.id LEFT JOIN fts_done d ON d.message_id=m.id
             WHERE m.expunge=0 AND (d.message_id IS NULL OR (d.full=0 AND b.message_id IS NOT NULL))
             ORDER BY m.date DESC LIMIT ?1",
        )?;
        let rows = st.query_map([limit], |r| {
            Ok(FtsTodo { id: r.get(0)?, subject: r.get(1)?, sender: r.get(2)?, preview: r.get(3)?, raw: r.get(4)? })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Fertig aufbereitete Einträge in einem Rutsch in den Suchindex schreiben (kurz, ohne Zerlegen).
    pub fn fts_write(&self, entries: &[FtsEntry]) -> Result<u32> {
        if entries.is_empty() {
            return Ok(0);
        }
        let tx = self.conn.unchecked_transaction()?;
        for e in entries {
            tx.execute("DELETE FROM mail_fts WHERE rowid=?1", [e.id])?;
            tx.execute(
                "INSERT INTO mail_fts(rowid, subject, sender, body) VALUES(?1, ?2, ?3, ?4)",
                params![e.id, e.subject, e.sender, e.body],
            )?;
            tx.execute(
                "INSERT OR REPLACE INTO fts_done(message_id, full) VALUES(?1, ?2)",
                params![e.id, e.full as i64],
            )?;
        }
        tx.commit()?;
        Ok(entries.len() as u32)
    }

    /// Mails, in denen eines der Suchwörter vorkommt (Wortanfang), beste Treffer zuerst, höchstens `limit`.
    pub fn fts_ranked(&self, terms: &[String], limit: u32) -> Result<Vec<i64>> {
        let parts: Vec<String> = terms
            .iter()
            .filter_map(|t| crate::mime::fts_query(t))
            .map(|q| format!("({q})"))
            .collect();
        if parts.is_empty() {
            return Ok(vec![]);
        }
        let query = parts.join(" OR ");
        let mut st = self.conn.prepare("SELECT rowid FROM mail_fts WHERE mail_fts MATCH ?1 ORDER BY rank LIMIT ?2")?;
        let rows = st.query_map(params![query, limit], |r| r.get(0))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Stand des Suchindex: (im Index, alle Mails).
    pub fn fts_state(&self) -> Result<(u64, u64)> {
        let total: i64 = self.conn.query_row("SELECT COUNT(*) FROM messages WHERE expunge=0", [], |r| r.get(0))?;
        let done: i64 = self.conn.query_row(
            "SELECT COUNT(*) FROM fts_done d JOIN messages m ON m.id=d.message_id WHERE m.expunge=0",
            [],
            |r| r.get(0),
        )?;
        Ok((done.max(0) as u64, total.max(0) as u64))
    }

    // ---------- Einstellungen ----------

    pub fn setting(&self, key: &str) -> Option<String> {
        self.conn
            .query_row("SELECT value FROM settings WHERE key=?1", [key], |r| {
                r.get(0)
            })
            .optional()
            .ok()
            .flatten()
    }

    pub fn set_setting(&self, key: &str, value: &str) -> Result<()> {
        self.conn.execute(
            "INSERT INTO settings(key,value) VALUES(?1,?2) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            params![key, value],
        )?;
        Ok(())
    }

    pub fn delete_setting(&self, key: &str) -> Result<()> {
        self.conn
            .execute("DELETE FROM settings WHERE key=?1", [key])?;
        Ok(())
    }

    /// Nachricht in einem Ordner anhand ihrer Message-ID (ohne spitze Klammern).
    pub fn find_by_message_id(&self, folder_id: i64, message_id: &str) -> Result<Option<i64>> {
        let bare = message_id.trim_matches(|c| c == '<' || c == '>' || c == ' ');
        let mut st = self.conn.prepare(
            "SELECT id FROM messages WHERE folder_id=?1 AND (message_id=?2 OR message_id=?3) AND expunge=0
             ORDER BY id DESC LIMIT 1",
        )?;
        let mut rows = st.query(params![folder_id, bare, format!("<{bare}>")])?;
        Ok(match rows.next()? {
            Some(r) => Some(r.get(0)?),
            None => None,
        })
    }

    /// Eine Mail eines Kontos anhand ihrer Message-ID, die gerade NICHT in `home` liegt
    /// (für „Aufräumen rückgängig“: wohin auch immer sie verschoben wurde).
    pub fn find_moved(&self, account_id: i64, home: i64, message_id: &str) -> Result<Option<i64>> {
        let bare = message_id.trim_matches(|c| c == '<' || c == '>' || c == ' ');
        if bare.is_empty() {
            return Ok(None);
        }
        let mut st = self.conn.prepare(
            "SELECT id FROM messages WHERE account_id=?1 AND folder_id<>?2 AND (message_id=?3 OR message_id=?4) AND expunge=0
             ORDER BY id DESC LIMIT 1",
        )?;
        let mut rows = st.query(params![account_id, home, bare, format!("<{bare}>")])?;
        Ok(match rows.next()? {
            Some(r) => Some(r.get(0)?),
            None => None,
        })
    }

    /// Die Message-ID einer Nachricht (leer, wenn unbekannt).
    pub fn message_id_header(&self, id: i64) -> String {
        self.conn
            .query_row("SELECT message_id FROM messages WHERE id=?1", [id], |r| {
                r.get::<_, String>(0)
            })
            .unwrap_or_default()
    }

    pub fn dev_secret(&self, key: &str) -> Option<String> {
        self.conn
            .query_row("SELECT value FROM dev_secrets WHERE key=?1", [key], |r| {
                r.get(0)
            })
            .optional()
            .ok()
            .flatten()
    }

    pub fn set_dev_secret(&self, key: &str, value: Option<&str>) -> Result<()> {
        match value {
            Some(v) => self.conn.execute(
                "INSERT INTO dev_secrets(key,value) VALUES(?1,?2) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                params![key, v],
            )?,
            None => self.conn.execute("DELETE FROM dev_secrets WHERE key=?1", [key])?,
        };
        Ok(())
    }

    // ---------- Konten ----------

    #[allow(clippy::too_many_arguments)]
    pub fn insert_account(
        &self,
        kind: AccountKind,
        name: &str,
        email: &str,
        color: &str,
        imap_host: &str,
        imap_port: u16,
        imap_security: Security,
        username: &str,
        smtp_host: &str,
        smtp_port: u16,
        smtp_security: Security,
    ) -> Result<i64> {
        self.conn.execute(
            "INSERT INTO accounts(kind,name,email,color,imap_host,imap_port,imap_security,username,smtp_host,smtp_port,smtp_security,created_at)
             VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,strftime('%s','now'))",
            params![
                if kind == AccountKind::Demo { "demo" } else { "imap" },
                name,
                email,
                color,
                imap_host,
                imap_port,
                imap_security.as_str(),
                username,
                smtp_host,
                smtp_port,
                smtp_security.as_str()
            ],
        )?;
        Ok(self.conn.last_insert_rowid())
    }

    pub fn accounts(&self) -> Result<Vec<AccountRow>> {
        let mut st = self.conn.prepare(
            "SELECT id,kind,name,email,color,imap_host,imap_port,imap_security,username,last_sync,smtp_host,smtp_port,smtp_security,label,logo FROM accounts ORDER BY id",
        )?;
        let rows = st
            .query_map([], account_from_row)?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(rows)
    }

    pub fn account(&self, id: i64) -> Result<AccountRow> {
        self.conn
            .query_row(
                "SELECT id,kind,name,email,color,imap_host,imap_port,imap_security,username,last_sync,smtp_host,smtp_port,smtp_security,label,logo FROM accounts WHERE id=?1",
                [id],
                account_from_row,
            )
            .optional()?
            .ok_or_else(|| crate::Mail42Error::NotFound(format!("Konto {id}")))
    }

    pub fn set_account_look(&self, id: i64, label: &str, logo: &str) -> Result<()> {
        self.conn.execute(
            "UPDATE accounts SET label=?2, logo=?3 WHERE id=?1",
            params![id, label, logo],
        )?;
        Ok(())
    }

    pub fn delete_account(&self, id: i64) -> Result<()> {
        self.conn
            .execute("DELETE FROM accounts WHERE id=?1", [id])?;
        Ok(())
    }

    /// Server-Einstellungen eines Kontos ändern (Name, Adresse, Posteingang, Benutzer, Postausgang).
    #[allow(clippy::too_many_arguments)]
    pub fn update_account_servers(
        &self,
        id: i64,
        name: &str,
        email: &str,
        imap_host: &str,
        imap_port: u16,
        imap_security: Security,
        username: &str,
        smtp_host: &str,
        smtp_port: u16,
        smtp_security: Security,
    ) -> Result<()> {
        self.conn.execute(
            "UPDATE accounts SET name=?2, email=?3, imap_host=?4, imap_port=?5, imap_security=?6, username=?7,
             smtp_host=?8, smtp_port=?9, smtp_security=?10 WHERE id=?1",
            params![
                id,
                name,
                email,
                imap_host,
                imap_port,
                imap_security.as_str(),
                username,
                smtp_host,
                smtp_port,
                smtp_security.as_str()
            ],
        )?;
        Ok(())
    }

    /// Postausgang: Port und Verschlüsselung (wenn Mail42 die passende Kombination selbst gefunden hat).
    pub fn set_smtp_transport(
        &self,
        id: i64,
        port: u16,
        security: crate::model::Security,
    ) -> Result<()> {
        self.conn.execute(
            "UPDATE accounts SET smtp_port=?2, smtp_security=?3 WHERE id=?1",
            params![id, port, security.as_str()],
        )?;
        Ok(())
    }

    pub fn set_last_sync(&self, id: i64, ts: i64) -> Result<()> {
        self.conn.execute(
            "UPDATE accounts SET last_sync=?2 WHERE id=?1",
            params![id, ts],
        )?;
        Ok(())
    }

    pub fn unread_in_inbox(&self, account_id: i64) -> Result<u32> {
        Ok(self.conn.query_row(
            "SELECT COUNT(*) FROM messages m JOIN folders f ON f.id=m.folder_id
             WHERE m.account_id=?1 AND f.role='inbox' AND m.seen=0 AND m.expunge=0",
            [account_id],
            |r| r.get(0),
        )?)
    }

    // ---------- Ordner ----------

    pub fn upsert_folder(
        &self,
        account_id: i64,
        path: &str,
        name: &str,
        role: FolderRole,
        depth: u32,
        delim: &str,
    ) -> Result<i64> {
        self.conn.execute(
            "INSERT INTO folders(account_id,path,name,role,depth,delim) VALUES(?1,?2,?3,?4,?5,?6)
             ON CONFLICT(account_id,path) DO UPDATE SET name=excluded.name, role=excluded.role, depth=excluded.depth, delim=excluded.delim",
            params![account_id, path, name, role.as_str(), depth, delim],
        )?;
        Ok(self.conn.query_row(
            "SELECT id FROM folders WHERE account_id=?1 AND path=?2",
            params![account_id, path],
            |r| r.get(0),
        )?)
    }

    pub fn folders(&self, account_id: i64) -> Result<Vec<FolderRow>> {
        let mut st = self.conn.prepare(
            "SELECT f.id,f.account_id,f.path,f.name,f.role,f.depth,f.uidvalidity,f.delim,
                    (SELECT COUNT(*) FROM messages m WHERE m.folder_id=f.id AND m.seen=0 AND m.expunge=0)
             FROM folders f WHERE f.account_id=?1",
        )?;
        let mut rows = st
            .query_map([account_id], |r| {
                Ok(FolderRow {
                    id: r.get(0)?,
                    account_id: r.get(1)?,
                    path: r.get(2)?,
                    name: r.get(3)?,
                    role: FolderRole::parse(&r.get::<_, String>(4)?),
                    depth: r.get(5)?,
                    uidvalidity: r.get(6)?,
                    delim: r.get(7)?,
                    unread: r.get(8)?,
                })
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        rows.sort_by(|a, b| {
            a.role
                .order()
                .cmp(&b.role.order())
                .then(a.path.to_lowercase().cmp(&b.path.to_lowercase()))
        });
        Ok(rows)
    }

    pub fn folder(&self, id: i64) -> Result<FolderRow> {
        let account_id: i64 = self
            .conn
            .query_row("SELECT account_id FROM folders WHERE id=?1", [id], |r| {
                r.get(0)
            })
            .optional()?
            .ok_or_else(|| crate::Mail42Error::NotFound(format!("Ordner {id}")))?;
        self.folders(account_id)?
            .into_iter()
            .find(|f| f.id == id)
            .ok_or_else(|| crate::Mail42Error::NotFound(format!("Ordner {id}")))
    }

    /// Wenn sich UIDVALIDITY ändert, sind alle gespeicherten UIDs ungültig.
    pub fn reset_folder_if_uidvalidity_changed(
        &self,
        folder_id: i64,
        uidvalidity: u32,
    ) -> Result<()> {
        let old: u32 = self.conn.query_row(
            "SELECT uidvalidity FROM folders WHERE id=?1",
            [folder_id],
            |r| r.get(0),
        )?;
        if old != uidvalidity {
            self.conn
                .execute("DELETE FROM messages WHERE folder_id=?1", [folder_id])?;
            self.conn.execute(
                "UPDATE folders SET uidvalidity=?2 WHERE id=?1",
                params![folder_id, uidvalidity],
            )?;
        }
        Ok(())
    }

    // ---------- Nachrichten ----------

    /// Was lokal von diesem Ordner bekannt ist (UID auf dem Server → Nachricht).
    /// Mails, die gerade verschoben werden, zählen noch zu ihrem alten Ordner,
    /// bis der Server die Verschiebung bestätigt hat.
    pub fn known_uids(&self, folder_id: i64) -> Result<HashMap<u32, i64>> {
        let mut st = self.conn.prepare(
            "SELECT uid,id FROM messages WHERE folder_id=?1 AND orig_folder IS NULL AND uid>0
             UNION ALL
             SELECT orig_uid,id FROM messages WHERE orig_folder=?1 AND orig_uid>0",
        )?;
        let map = st
            .query_map([folder_id], |r| {
                Ok((r.get::<_, u32>(0)?, r.get::<_, i64>(1)?))
            })?
            .collect::<rusqlite::Result<HashMap<_, _>>>()?;
        Ok(map)
    }

    pub fn insert_message(
        &self,
        account_id: i64,
        folder_id: i64,
        m: &NewMessage<'_>,
    ) -> Result<i64> {
        let p = m.parsed;
        let inserted = self.conn.execute(
            "INSERT INTO messages(account_id,folder_id,uid,message_id,subject,from_name,from_email,to_list,date,preview,
                                  seen,flagged,answered,has_attachments,is_newsletter,has_invite,is_invoice,keywords,refs)
             VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18,?19)
             ON CONFLICT(folder_id,uid) DO NOTHING",
            params![
                account_id,
                folder_id,
                m.uid,
                p.message_id,
                p.subject,
                p.from_name,
                p.from_email,
                p.to_emails.join(","),
                p.date,
                p.preview,
                m.seen,
                m.flagged,
                m.answered,
                p.has_attachments,
                p.is_newsletter,
                p.has_invite,
                p.is_invoice,
                m.keywords.join("\n"),
                p.refs.join(" ")
            ],
        )?;
        let id = self.conn.last_insert_rowid();
        if inserted == 1 {
            if let Some(raw) = m.raw {
                self.set_raw(id, raw)?;
            }
        }
        Ok(id)
    }

    pub fn update_flags(
        &self,
        id: i64,
        seen: bool,
        flagged: bool,
        answered: bool,
        keywords: &[String],
    ) -> Result<()> {
        // Lokale Änderungen, die noch nicht beim Server sind, gewinnen.
        let pending: bool = self
            .conn
            .query_row(
                "SELECT 1 FROM pending_flags WHERE message_id=?1",
                [id],
                |_| Ok(true),
            )
            .optional()?
            .unwrap_or(false);
        // Dasselbe gilt für Kategorien und Bearbeitungsstand.
        let own_keywords: bool = self
            .conn
            .query_row(
                "SELECT 1 FROM pending_keywords WHERE message_id=?1 LIMIT 1",
                [id],
                |_| Ok(true),
            )
            .optional()?
            .unwrap_or(false);
        let kept;
        let keywords: &[String] = if own_keywords {
            kept = self.message(id)?.keywords;
            &[kept][..]
        } else {
            keywords
        };
        if pending {
            self.conn.execute(
                "UPDATE messages SET answered=?2, keywords=?3 WHERE id=?1",
                params![id, answered, keywords.join("\n")],
            )?;
        } else {
            self.conn.execute(
                "UPDATE messages SET seen=?2, flagged=?3, answered=?4, keywords=?5 WHERE id=?1",
                params![id, seen, flagged, answered, keywords.join("\n")],
            )?;
        }
        Ok(())
    }

    pub fn delete_messages(&self, ids: &[i64]) -> Result<()> {
        let mut st = self.conn.prepare("DELETE FROM messages WHERE id=?1")?;
        for id in ids {
            st.execute([id])?;
        }
        Ok(())
    }

    pub fn set_local_flags(
        &self,
        id: i64,
        seen: Option<bool>,
        flagged: Option<bool>,
    ) -> Result<()> {
        if let Some(s) = seen {
            self.conn
                .execute("UPDATE messages SET seen=?2 WHERE id=?1", params![id, s])?;
        }
        if let Some(f) = flagged {
            self.conn
                .execute("UPDATE messages SET flagged=?2 WHERE id=?1", params![id, f])?;
        }
        Ok(())
    }

    pub fn queue_flags(&self, id: i64) -> Result<()> {
        self.conn.execute(
            "INSERT INTO pending_flags(message_id,seen,flagged) SELECT id,seen,flagged FROM messages WHERE id=?1
             ON CONFLICT(message_id) DO UPDATE SET seen=excluded.seen, flagged=excluded.flagged",
            [id],
        )?;
        Ok(())
    }

    /// (Nachrichten-ID, Ordnerpfad, UID, gelesen, markiert) für ein Konto.
    pub fn pending_flags(&self, account_id: i64) -> Result<Vec<PendingFlags>> {
        let mut st = self.conn.prepare(
            "SELECT m.id, f.path, COALESCE(m.orig_uid, m.uid), p.seen, p.flagged FROM pending_flags p
             JOIN messages m ON m.id=p.message_id
             JOIN folders f ON f.id=COALESCE(m.orig_folder, m.folder_id)
             WHERE m.account_id=?1 AND COALESCE(m.orig_uid, m.uid)>0",
        )?;
        let rows = st
            .query_map([account_id], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(rows)
    }

    /// Schlüsselwörter einer Mail lokal ersetzen (eins pro Eintrag).
    pub fn set_keywords(&self, id: i64, keywords: &[String]) -> Result<()> {
        self.conn.execute(
            "UPDATE messages SET keywords=?2 WHERE id=?1",
            params![id, keywords.join("\n")],
        )?;
        Ok(())
    }

    /// Ein Schlüsselwort für den Server vormerken: setzen (`put`) oder entfernen.
    pub fn queue_keyword(&self, id: i64, keyword: &str, put: bool) -> Result<()> {
        self.conn.execute(
            "INSERT INTO pending_keywords(message_id,keyword,put) VALUES(?1,?2,?3)
             ON CONFLICT(message_id,keyword) DO UPDATE SET put=excluded.put",
            params![id, keyword, put],
        )?;
        Ok(())
    }

    /// (Nachrichten-ID, Ordnerpfad, UID, Schlüsselwort, setzen) für ein Konto.
    pub fn pending_keywords(&self, account_id: i64) -> Result<Vec<PendingKeyword>> {
        let mut st = self.conn.prepare(
            "SELECT m.id, f.path, COALESCE(m.orig_uid, m.uid), p.keyword, p.put FROM pending_keywords p
             JOIN messages m ON m.id=p.message_id
             JOIN folders f ON f.id=COALESCE(m.orig_folder, m.folder_id)
             WHERE m.account_id=?1 AND COALESCE(m.orig_uid, m.uid)>0
             ORDER BY f.path, p.put",
        )?;
        let rows = st
            .query_map([account_id], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(rows)
    }

    pub fn clear_pending_keyword(&self, id: i64, keyword: &str) -> Result<()> {
        self.conn.execute(
            "DELETE FROM pending_keywords WHERE message_id=?1 AND keyword=?2",
            params![id, keyword],
        )?;
        Ok(())
    }

    pub fn clear_pending(&self, id: i64) -> Result<()> {
        self.conn
            .execute("DELETE FROM pending_flags WHERE message_id=?1", [id])?;
        Ok(())
    }

    // ---------- Verschieben und Löschen ----------

    /// Mail lokal sofort in den Zielordner legen (`None` = endgültig löschen).
    /// Der Server folgt später; bis dahin lässt sich das rückgängig machen.
    pub fn begin_move(&self, id: i64, target_folder: Option<i64>, now: i64) -> Result<()> {
        // Der Platzhalter für die UID ist negativ und damit nie eine echte Server-UID.
        match target_folder {
            Some(target) => self.conn.execute(
                "UPDATE messages SET orig_folder=COALESCE(orig_folder, folder_id), orig_uid=COALESCE(orig_uid, uid),
                        folder_id=?2, uid=-id, expunge=0, moved_at=?3 WHERE id=?1",
                params![id, target, now],
            )?,
            None => self.conn.execute(
                "UPDATE messages SET orig_folder=COALESCE(orig_folder, folder_id), orig_uid=COALESCE(orig_uid, uid),
                        uid=-id, expunge=1, moved_at=?2 WHERE id=?1",
                params![id, now],
            )?,
        };
        Ok(())
    }

    /// Ordner, in dem die Mail auf dem Server noch liegt, falls sie gerade verschoben wird.
    pub fn move_origin(&self, id: i64) -> Result<Option<i64>> {
        Ok(self
            .conn
            .query_row("SELECT orig_folder FROM messages WHERE id=?1", [id], |r| {
                r.get(0)
            })
            .optional()?
            .flatten())
    }

    /// Verschieben zurücknehmen. `false`, wenn der Server schon gefolgt ist.
    pub fn undo_move(&self, id: i64) -> Result<bool> {
        let n = self.conn.execute(
            "UPDATE messages SET folder_id=orig_folder, uid=orig_uid, orig_folder=NULL, orig_uid=NULL, expunge=0, moved_at=0
             WHERE id=?1 AND orig_folder IS NOT NULL",
            [id],
        )?;
        Ok(n > 0)
    }

    /// Offene Verschiebungen eines Kontos, die älter als `before` sind.
    pub fn pending_moves(&self, account_id: i64, before: i64) -> Result<Vec<PendingMove>> {
        let mut st = self.conn.prepare(
            "SELECT m.id, src.path, m.orig_uid, CASE WHEN m.expunge=1 THEN NULL ELSE dst.path END, m.folder_id
             FROM messages m JOIN folders src ON src.id=m.orig_folder JOIN folders dst ON dst.id=m.folder_id
             WHERE m.account_id=?1 AND m.orig_folder IS NOT NULL AND m.moved_at<=?2
             ORDER BY src.path, dst.path",
        )?;
        let rows = st
            .query_map(params![account_id, before], |r| {
                Ok(PendingMove {
                    id: r.get(0)?,
                    source_path: r.get(1)?,
                    uid: r.get::<_, i64>(2)?.max(0) as u32,
                    target_path: r.get(3)?,
                    target_folder: r.get(4)?,
                })
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(rows)
    }

    /// Verschiebung ohne Server abschließen (Demo-Konto): Die Mail gehört jetzt fest in den Zielordner.
    pub fn settle_move_locally(&self, id: i64) -> Result<()> {
        self.conn
            .execute("DELETE FROM messages WHERE id=?1 AND expunge=1", [id])?;
        self.conn.execute(
            "UPDATE messages SET orig_folder=NULL, orig_uid=NULL, moved_at=0,
                    uid=(SELECT MAX(COALESCE(MAX(x.uid),0),0)+1 FROM messages x WHERE x.folder_id=messages.folder_id)
             WHERE id=?1 AND orig_folder IS NOT NULL",
            [id],
        )?;
        Ok(())
    }

    pub fn message(&self, id: i64) -> Result<MsgRow> {
        self.conn
            .query_row(
                &format!("SELECT {MSG_COLS} FROM messages m JOIN folders f ON f.id=m.folder_id WHERE m.id=?1"),
                [id],
                msg_from_row,
            )
            .optional()?
            .ok_or_else(|| crate::Mail42Error::NotFound(format!("Nachricht {id}")))
    }

    pub fn raw(&self, id: i64) -> Result<Option<Vec<u8>>> {
        Ok(self.conn.query_row(
            "SELECT b.raw FROM messages m LEFT JOIN bodies b ON b.message_id=m.id WHERE m.id=?1",
            [id],
            |r| r.get(0),
        )?)
    }

    pub fn set_raw(&self, id: i64, raw: &[u8]) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO bodies(message_id, raw) VALUES(?1, ?2)",
            params![id, raw],
        )?;
        Ok(())
    }

    /// Mails seit `since`, von denen nur der Kopf gespeichert ist (neueste zuerst), für das Vorladen im
    /// Hintergrund: (Nummer, Ordnerpfad, UID auf dem Server). Papierkorb und Spam bleiben außen vor.
    pub fn header_only(&self, account_id: i64, since: i64, limit: u32) -> Result<Vec<(i64, String, u32)>> {
        let mut st = self.conn.prepare_cached(
            "SELECT m.id, f.path, m.uid FROM messages m JOIN folders f ON f.id=m.folder_id
             LEFT JOIN bodies b ON b.message_id=m.id
             WHERE m.account_id=?1 AND m.date>=?2 AND m.expunge=0 AND m.uid>0 AND m.orig_folder IS NULL
               AND b.message_id IS NULL AND f.role NOT IN ('trash','junk')
               AND m.id NOT IN (SELECT message_id FROM prefetch_skip)
             ORDER BY m.date DESC LIMIT ?3",
        )?;
        let rows = st.query_map(params![account_id, since, limit], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Diese Mails beim Vorladen nicht mehr versuchen.
    pub fn skip_prefetch(&self, ids: &[i64]) -> Result<()> {
        for id in ids {
            self.conn.execute("INSERT OR IGNORE INTO prefetch_skip(message_id) VALUES(?1)", [id])?;
        }
        Ok(())
    }

    /// Nachgeladenen Inhalt speichern und die Angaben der Liste (Vorschau, Anhang, Newsletter …) aus der ganzen
    /// Mail nachziehen; vorher kannte Mail42 nur den Kopf.
    pub fn store_full(&self, id: i64, raw: &[u8], p: &Parsed) -> Result<()> {
        self.set_raw(id, raw)?;
        self.conn.execute(
            "UPDATE messages SET preview=?2, has_attachments=(has_attachments OR ?3), is_newsletter=?4, has_invite=?5,
                                 is_invoice=?6 WHERE id=?1",
            params![id, p.preview, p.has_attachments, p.is_newsletter, p.has_invite, p.is_invoice],
        )?;
        Ok(())
    }

    /// Vorschauen, die noch Newsletter-Reste enthalten (CSS, &zwnj;, Links), einmal aus der gespeicherten
    /// Mail neu bilden. Höchstens `limit` Stück pro Aufruf, damit der Abgleich nicht lange hängt.
    pub fn refresh_previews(&self, limit: u32) -> Result<u32> {
        let ids: Vec<(i64, Vec<u8>)> = {
            let mut st = self.conn.prepare(
                "SELECT m.id, b.raw FROM messages m JOIN bodies b ON b.message_id=m.id
                 WHERE (m.preview LIKE '%{%' OR m.preview LIKE '%&%' OR m.preview LIKE '%[%'
                        OR m.preview LIKE '%http%' OR m.preview LIKE '<%' OR m.preview LIKE '%' || char(8204) || '%'
                        OR m.preview LIKE '%' || char(847) || '%' OR m.preview LIKE '%' || char(8203) || '%')
                   AND m.id NOT IN (SELECT CAST(substr(key, 9) AS INTEGER) FROM settings WHERE key LIKE 'pv2done:%')
                 ORDER BY m.date DESC LIMIT ?1",
            )?;
            let rows = st.query_map([limit], |r| Ok((r.get(0)?, r.get(1)?)))?;
            rows.collect::<rusqlite::Result<_>>()?
        };
        let mut changed = 0;
        for (id, raw) in &ids {
            let preview = crate::mime::summarize(raw, 0).preview;
            if crate::mime::preview_needs_tidy(&preview) {
                // Lässt sich nicht weiter säubern (etwa ein echtes „&“ im Text): nicht wieder anfassen.
                self.set_setting(&format!("pv2done:{id}"), "1")?;
            }
            self.conn.execute(
                "UPDATE messages SET preview=?2 WHERE id=?1",
                params![id, preview],
            )?;
            changed += 1;
        }
        Ok(changed)
    }

    /// Wo Mails eines Absenders bisher abgelegt wurden: (Absender, Ordner, Anzahl), nur eigene Ordner.
    pub fn filed_by_sender(&self, account_id: i64) -> Result<Vec<(String, i64, u32)>> {
        let mut st = self.conn.prepare(
            "SELECT lower(m.from_email), m.folder_id, COUNT(*) FROM messages m JOIN folders f ON f.id=m.folder_id
             WHERE m.account_id=?1 AND f.role='other' AND m.expunge=0 AND m.from_email<>''
             GROUP BY lower(m.from_email), m.folder_id",
        )?;
        let rows = st
            .query_map([account_id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(rows)
    }

    /// Nach dem Antworten: Die Ursprungsmail gilt als beantwortet.
    pub fn set_answered(&self, id: i64) -> Result<()> {
        self.conn
            .execute("UPDATE messages SET answered=1 WHERE id=?1", [id])?;
        Ok(())
    }

    /// Nächste freie Nummer in einem Ordner ohne Server (Demo-Postfach).
    pub fn next_local_uid(&self, folder_id: i64) -> Result<u32> {
        Ok(self.conn.query_row(
            "SELECT MAX(COALESCE(MAX(uid),0),0)+1 FROM messages WHERE folder_id=?1",
            [folder_id],
            |r| r.get(0),
        )?)
    }

    /// Adressen, die zu einer Eingabe passen: zuerst Leute, denen man schon geschrieben hat,
    /// dann häufige Absender. Als „Name <adresse>“.
    pub fn contacts(&self, query: &str, limit: usize) -> Result<Vec<String>> {
        let q = query.trim().to_lowercase();
        if q.is_empty() {
            return Ok(vec![]);
        }
        let like = format!("%{}%", q.replace(['%', '_'], ""));
        let known = self.sent_recipients()?;
        let own = self.own_addresses()?;
        let mut st = self.conn.prepare(
            "SELECT MAX(from_name), from_email, COUNT(*) FROM messages
             WHERE from_email<>'' AND (from_email LIKE ?1 OR from_name LIKE ?1)
             GROUP BY from_email ORDER BY COUNT(*) DESC LIMIT 40",
        )?;
        let mut rows: Vec<(bool, String, String)> = st
            .query_map([&like], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
            })?
            .filter_map(|r| r.ok())
            .filter(|(_, email)| !own.contains(&email.to_lowercase()))
            .map(|(name, email)| (known.contains(&email.to_lowercase()), name, email))
            .collect();
        // Empfänger, die nie selbst geschrieben haben, kennen wir nur als Adresse.
        let mut extra: Vec<&String> = known
            .iter()
            .filter(|e| e.contains(&q) && !own.contains(*e))
            .filter(|e| !rows.iter().any(|(_, _, have)| have.eq_ignore_ascii_case(e)))
            .collect();
        extra.sort();
        rows.sort_by_key(|(known, _, _)| !*known); // stabil: Bekannte zuerst, sonst nach Häufigkeit
        let mut out: Vec<String> = vec![];
        for (known, name, email) in &rows {
            if *known {
                out.push(crate::mime::display_addr(name, email));
            }
        }
        out.extend(extra.into_iter().cloned());
        for (known, name, email) in &rows {
            if !*known {
                out.push(crate::mime::display_addr(name, email));
            }
        }
        out.truncate(limit);
        Ok(out)
    }

    pub fn folder_path_of(&self, id: i64) -> Result<String> {
        Ok(self.conn.query_row(
            "SELECT f.path FROM messages m JOIN folders f ON f.id=COALESCE(m.orig_folder, m.folder_id) WHERE m.id=?1",
            [id],
            |r| r.get(0),
        )?)
    }

    pub fn list(
        &self,
        filter: &MessageFilter,
        search: Option<&str>,
        limit: u32,
    ) -> Result<Vec<MsgRow>> {
        let Some((mut sql, args)) = Self::filter_sql(MSG_COLS, filter, search) else {
            return Ok(vec![]);
        };
        sql.push_str(&format!(" ORDER BY m.date DESC LIMIT {limit}"));
        let mut st = self.conn.prepare_cached(&sql)?;
        let rows = st
            .query_map(rusqlite::params_from_iter(args), msg_from_row)?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(rows)
    }

    /// Für die Zahlen an den Reitern (Tempo, Kai 17.12.2026): je Mail nur (Newsletter?, angeheftet?, Ordnerrolle
    /// Posteingang?) der neuesten `limit` Mails, ohne die ganzen Zeilen zu laden.
    pub fn list_flags(
        &self,
        filter: &MessageFilter,
        search: Option<&str>,
        limit: u32,
    ) -> Result<Vec<(bool, bool, bool)>> {
        let Some((mut sql, args)) =
            Self::filter_sql("m.is_newsletter, m.flagged, m.keywords, f.role", filter, search)
        else {
            return Ok(vec![]);
        };
        sql.push_str(&format!(" ORDER BY m.date DESC LIMIT {limit}"));
        let mut st = self.conn.prepare_cached(&sql)?;
        let rows = st
            .query_map(rusqlite::params_from_iter(args), |r| {
                let keywords: String = r.get(2)?;
                let role: String = r.get(3)?;
                Ok((
                    r.get::<_, bool>(0)?,
                    r.get::<_, bool>(1)? || crate::team::is_pinned(&keywords),
                    FolderRole::parse(&role) == FolderRole::Inbox,
                ))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(rows)
    }

    /// Höchste Nummer einer Mail (0 ohne Mails).
    pub fn max_message_id(&self) -> Result<i64> {
        Ok(self.conn.query_row("SELECT COALESCE(MAX(id),0) FROM messages", [], |r| r.get(0))?)
    }

    /// Wie viele Mails zu einem Filter passen, ohne sie zu laden (für Zähler in Seitenleiste und Startseite).
    pub fn count(&self, filter: &MessageFilter) -> Result<u32> {
        let Some((sql, args)) = Self::filter_sql("COUNT(*)", filter, None) else {
            return Ok(0);
        };
        let n: i64 = self
            .conn
            .prepare_cached(&sql)?
            .query_row(rusqlite::params_from_iter(args), |r| r.get(0))?;
        Ok(n.max(0) as u32)
    }

    /// SQL und Werte für einen Filter samt Suche. `None`, wenn sicher nichts passt.
    fn filter_sql(
        cols: &str,
        filter: &MessageFilter,
        search: Option<&str>,
    ) -> Option<(String, Vec<rusqlite::types::Value>)> {
        let mut sql =
            format!("SELECT {cols} FROM messages m JOIN folders f ON f.id=m.folder_id WHERE m.expunge=0 AND ");
        let mut args: Vec<rusqlite::types::Value> = vec![];
        match filter {
            MessageFilter::AllInboxes => sql.push_str("f.role='inbox'"),
            MessageFilter::Unread => sql.push_str("f.role='inbox' AND m.seen=0"),
            MessageFilter::Flagged => {
                sql.push_str("m.flagged=1 AND f.role NOT IN ('trash','junk')")
            }
            MessageFilter::Folder(id) => {
                sql.push_str("m.folder_id=?");
                args.push((*id).into());
            }
            MessageFilter::AccountInbox(id) => {
                sql.push_str("m.account_id=? AND f.role='inbox'");
                args.push((*id).into());
            }
            MessageFilter::Invites => sql.push_str("m.has_invite=1 AND f.role='inbox'"),
            MessageFilter::Invoices => {
                sql.push_str("m.is_invoice=1 AND f.role NOT IN ('trash','junk','sent','drafts')")
            }
            MessageFilter::Newsletters => sql.push_str("m.is_newsletter=1 AND f.role='inbox'"),
            MessageFilter::Ids(ids) => {
                if ids.is_empty() {
                    return None;
                }
                sql.push_str(&format!(
                    "m.id IN ({})",
                    ids.iter()
                        .map(|i| i.to_string())
                        .collect::<Vec<_>>()
                        .join(",")
                ));
            }
            MessageFilter::Everything => sql.push_str("f.role NOT IN ('trash','junk')"),
            MessageFilter::EverythingWithTrash => sql.push_str("1=1"),
            MessageFilter::Sent => sql.push_str("f.role='sent'"),
            MessageFilter::Drafts => sql.push_str("f.role='drafts'"),
            MessageFilter::Attachments => {
                sql.push_str("m.has_attachments=1 AND f.role NOT IN ('trash','junk')")
            }
            MessageFilter::Snoozed => sql.push_str("m.id IN (SELECT message_id FROM snoozes)"),
            MessageFilter::InboxAfter(id) => {
                sql.push_str("m.id>? AND f.role='inbox'");
                args.push((*id).into());
            }
            MessageFilter::Category(name) => {
                // Schlagwörter stehen zeilenweise in einer Spalte.
                sql.push_str(
                    "f.role NOT IN ('trash','junk') AND instr(char(10)||m.keywords||char(10), char(10)||?||char(10))>0",
                );
                args.push(name.clone().into());
            }
        }
        // Zurückgestelltes bleibt bis zu seinem Zeitpunkt aus allen Listen heraus.
        if !matches!(filter, MessageFilter::Snoozed | MessageFilter::Ids(_)) {
            sql.push_str(" AND m.id NOT IN (SELECT message_id FROM snoozes)");
        }
        if let Some(q) = search.map(str::trim).filter(|q| !q.is_empty()) {
            let query = crate::search::parse(q, chrono::Local::now());
            let like = |text: &str| format!("%{}%", text.replace(['%', '_'], ""));
            if !query.text.is_empty() {
                // Kopf und Vorschau wie bisher, dazu der Volltext aus dem Suchindex (Kai, 12.12.2026).
                // „arzt oder praxis oder befund“: eines davon reicht (für Deep Thought und Themen-Suchen).
                let lower = query.text.to_lowercase();
                let alternatives: Vec<String> = lower
                    .split(" oder ")
                    .flat_map(|p| p.split(" or "))
                    .map(|p| p.trim().to_string())
                    .filter(|p| !p.is_empty())
                    .collect();
                sql.push_str(" AND (");
                let mut fts_parts: Vec<String> = vec![];
                for (i, alt) in alternatives.iter().enumerate() {
                    if i > 0 {
                        sql.push_str(" OR ");
                    }
                    sql.push_str("m.subject LIKE ? OR m.from_name LIKE ? OR m.from_email LIKE ? OR m.preview LIKE ?");
                    for _ in 0..4 {
                        args.push(like(alt).into());
                    }
                    if let Some(fts) = crate::mime::fts_query(alt) {
                        fts_parts.push(format!("({fts})"));
                    }
                }
                if !fts_parts.is_empty() {
                    sql.push_str(" OR m.id IN (SELECT rowid FROM mail_fts WHERE mail_fts MATCH ?)");
                    args.push(fts_parts.join(" OR ").into());
                }
                sql.push(')');
            }
            for sender in &query.from {
                sql.push_str(" AND (m.from_name LIKE ? OR m.from_email LIKE ?)");
                for _ in 0..2 {
                    args.push(like(sender).into());
                }
            }
            if query.attachment {
                sql.push_str(" AND m.has_attachments=1");
            }
            if query.unread {
                sql.push_str(" AND m.seen=0");
            }
            if let Some(since) = query.since {
                sql.push_str(" AND m.date>=?");
                args.push(since.into());
            }
            if let Some(account) = query.account {
                sql.push_str(" AND m.account_id=?");
                args.push(account.into());
            }
        }
        Some((sql, args))
    }

    // ---------- Zurückstellen ----------

    pub fn snooze(&self, id: i64, until: i64) -> Result<()> {
        self.conn.execute(
            "INSERT INTO snoozes(message_id, until) VALUES(?1, ?2)
             ON CONFLICT(message_id) DO UPDATE SET until=excluded.until",
            params![id, until],
        )?;
        Ok(())
    }

    pub fn unsnooze(&self, id: i64) -> Result<bool> {
        Ok(self
            .conn
            .execute("DELETE FROM snoozes WHERE message_id=?1", [id])?
            > 0)
    }

    /// Alle zurückgestellten Mails mit ihrem Zeitpunkt, die nächste zuerst.
    /// Einträge zu Mails, die es nicht mehr gibt, werden dabei aufgeräumt.
    pub fn snoozes(&self) -> Result<Vec<(i64, i64)>> {
        self.conn.execute(
            "DELETE FROM snoozes WHERE message_id NOT IN (SELECT id FROM messages WHERE expunge=0)",
            [],
        )?;
        let mut st = self
            .conn
            .prepare("SELECT message_id, until FROM snoozes ORDER BY until")?;
        let rows = st
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(rows)
    }

    /// Alle Adressen, an die aus „Gesendet“ geschrieben wurde (für „Wartet auf Antwort“).
    pub fn sent_recipients(&self) -> Result<std::collections::HashSet<String>> {
        let mut st = self.conn.prepare(
            "SELECT m.to_list FROM messages m JOIN folders f ON f.id=m.folder_id WHERE f.role='sent'",
        )?;
        let mut set = std::collections::HashSet::new();
        for row in st.query_map([], |r| r.get::<_, String>(0))? {
            for e in row?.split(',') {
                let e = e.trim();
                if !e.is_empty() {
                    set.insert(e.to_lowercase());
                }
            }
        }
        Ok(set)
    }

    /// Alle vergebenen Kategorien mit der Zahl ungelesener Mails, alphabetisch.
    pub fn categories(&self) -> Result<Vec<(String, u32)>> {
        let mut st = self.conn.prepare(
            "SELECT m.keywords, m.seen FROM messages m JOIN folders f ON f.id=m.folder_id \
             WHERE m.keywords<>'' AND m.expunge=0 AND f.role NOT IN ('trash','junk')",
        )?;
        let mut map = std::collections::BTreeMap::<String, u32>::new();
        for row in st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, bool>(1)?)))? {
            let (keywords, seen) = row?;
            for k in keywords
                .split('\n')
                .filter(|k| !k.is_empty() && !crate::team::is_internal(k))
            {
                *map.entry(k.to_string()).or_default() += u32::from(!seen);
            }
        }
        Ok(map.into_iter().collect())
    }

    // ---------- OpenPGP ----------

    /// Legt einen öffentlichen Schlüssel ab. `account_id` ist gesetzt, wenn es der eigene
    /// Schlüssel eines Kontos ist. Ein schon bekannter Schlüssel wird aufgefrischt, bleibt aber
    /// ein eigener, wenn er es war.
    pub fn put_pgp_key(
        &self,
        info: &crate::pgp::PublicInfo,
        account_id: Option<i64>,
        now: i64,
    ) -> Result<()> {
        self.conn.execute(
            "INSERT INTO pgp_keys(fingerprint,user_id,emails,armored,account_id,added)
             VALUES(?1,?2,?3,?4,?5,?6)
             ON CONFLICT(fingerprint) DO UPDATE SET user_id=excluded.user_id,
               emails=excluded.emails, armored=excluded.armored,
               account_id=COALESCE(excluded.account_id, pgp_keys.account_id)",
            rusqlite::params![
                info.fingerprint,
                info.user_ids.first().cloned().unwrap_or_default(),
                info.emails.join("\n"),
                info.armored,
                account_id,
                now
            ],
        )?;
        Ok(())
    }

    /// Alle Schlüssel: (Fingerabdruck, Name, Adressen je Zeile, Schlüsseltext, Konto, seit).
    pub fn pgp_keys(&self) -> Result<Vec<PgpKeyRow>> {
        let mut st = self.conn.prepare(
            "SELECT fingerprint,user_id,emails,armored,account_id FROM pgp_keys
             ORDER BY account_id IS NULL, user_id COLLATE NOCASE",
        )?;
        let rows = st.query_map([], |r| {
            Ok(PgpKeyRow {
                fingerprint: r.get(0)?,
                user_id: r.get(1)?,
                emails: r
                    .get::<_, String>(2)?
                    .split('\n')
                    .filter(|e| !e.is_empty())
                    .map(str::to_string)
                    .collect(),
                armored: r.get(3)?,
                account_id: r.get(4)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<Vec<_>, _>>()?)
    }

    pub fn delete_pgp_key(&self, fingerprint: &str) -> Result<()> {
        self.conn
            .execute("DELETE FROM pgp_keys WHERE fingerprint=?1", [fingerprint])?;
        Ok(())
    }

    /// Namen, die als Bearbeiter an einer Mail stehen.
    pub fn handlers(&self) -> Result<Vec<String>> {
        let mut st = self
            .conn
            .prepare("SELECT DISTINCT keywords FROM messages WHERE keywords LIKE '%m42.von.%'")?;
        let mut out = vec![];
        for row in st.query_map([], |r| r.get::<_, String>(0))? {
            let who = crate::team::read(&row?).1;
            if !who.is_empty() && !out.contains(&who) {
                out.push(who);
            }
        }
        Ok(out)
    }

    /// Eigene Adressen: alle Konten, dazu Adressen, die man mit „Das bin ich“ bestätigt hat.
    /// Gmail und Googlemail sind dasselbe Postfach und zählen beide.
    pub fn own_addresses(&self) -> Result<std::collections::HashSet<String>> {
        let mut out: std::collections::HashSet<String> = self
            .accounts()?
            .into_iter()
            .map(|a| a.email.trim().to_lowercase())
            .collect();
        out.extend(
            self.setting("own_extra")
                .unwrap_or_default()
                .split('\n')
                .map(|a| a.trim().to_lowercase())
                .filter(|a| a.contains('@')),
        );
        let twins: Vec<String> = out
            .iter()
            .filter_map(|a| {
                let (user, domain) = a.split_once('@')?;
                match domain {
                    "gmail.com" => Some(format!("{user}@googlemail.com")),
                    "googlemail.com" => Some(format!("{user}@gmail.com")),
                    _ => None,
                }
            })
            .collect();
        out.extend(twins);
        Ok(out)
    }
}
