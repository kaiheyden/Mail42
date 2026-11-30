//! Datensätze, die die Oberflächen anzeigen. Sie sind bewusst „fertig für die
//! Anzeige“ (Datum schon formatiert, Absendername schon gewählt), damit die
//! Windows- und die Mac-App dieselbe Logik nicht zweimal schreiben müssen.

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AccountKind {
    Imap,
    Demo,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Security {
    /// Verschlüsselt ab der ersten Sekunde (IMAPS 993, SMTPS 465).
    Tls,
    /// Erst unverschlüsselt, dann STARTTLS (IMAP 143, Submission 587).
    StartTls,
    /// Nur für Tests im eigenen Netz.
    None,
}

impl Security {
    pub(crate) fn as_str(self) -> &'static str {
        match self {
            Security::Tls => "tls",
            Security::StartTls => "starttls",
            Security::None => "none",
        }
    }
    pub(crate) fn parse(s: &str) -> Self {
        match s {
            "starttls" => Security::StartTls,
            "none" => Security::None,
            _ => Security::Tls,
        }
    }
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct Account {
    pub id: i64,
    pub name: String,
    pub email: String,
    pub kind: AccountKind,
    /// Farbe als #RRGGBB, für den Punkt in der Seitenleiste.
    pub color: String,
    pub unread: u32,
    /// Letzter erfolgreicher Abgleich, schon formatiert („vor 3 Minuten“), leer wenn nie.
    pub last_sync_label: String,
}

/// Was der Nutzer beim Hinzufügen eines IMAP-Kontos eingibt.
#[derive(Debug, Clone, uniffi::Record)]
pub struct ImapAccountSettings {
    pub name: String,
    pub email: String,
    pub imap_host: String,
    pub imap_port: u16,
    pub imap_security: Security,
    pub username: String,
    pub password: String,
    pub smtp_host: String,
    pub smtp_port: u16,
    pub smtp_security: Security,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum FolderRole {
    Inbox,
    Sent,
    Drafts,
    Archive,
    Trash,
    Junk,
    Other,
}

impl FolderRole {
    pub(crate) fn as_str(self) -> &'static str {
        match self {
            FolderRole::Inbox => "inbox",
            FolderRole::Sent => "sent",
            FolderRole::Drafts => "drafts",
            FolderRole::Archive => "archive",
            FolderRole::Trash => "trash",
            FolderRole::Junk => "junk",
            FolderRole::Other => "other",
        }
    }
    pub(crate) fn parse(s: &str) -> Self {
        match s {
            "inbox" => FolderRole::Inbox,
            "sent" => FolderRole::Sent,
            "drafts" => FolderRole::Drafts,
            "archive" => FolderRole::Archive,
            "trash" => FolderRole::Trash,
            "junk" => FolderRole::Junk,
            _ => FolderRole::Other,
        }
    }
    /// Sortierung in der Seitenleiste, wie in Mac Mail.
    pub(crate) fn order(self) -> u8 {
        match self {
            FolderRole::Inbox => 0,
            FolderRole::Drafts => 1,
            FolderRole::Sent => 2,
            FolderRole::Archive => 3,
            FolderRole::Junk => 4,
            FolderRole::Trash => 5,
            FolderRole::Other => 6,
        }
    }
}

/// Symbol in der Seitenleiste. Jede Plattform übersetzt es in ihr eigenes
/// Symbol (Windows: Segoe Fluent Icons, Mac: SF Symbols).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum SidebarIcon {
    Home,
    Inbox,
    Flagged,
    Unread,
    Sent,
    Drafts,
    Archive,
    Trash,
    Junk,
    Folder,
    Account,
    /// Ich warte auf die Antwort von jemand anderem.
    Waiting,
    /// Kategorie; der Punkt bekommt die Farbe aus `SidebarItem.color`.
    Category,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct SidebarItem {
    /// Schlüssel für [`crate::MailEngine::messages`], z. B. `home`, `all-inboxes`, `folder:12`.
    pub key: String,
    pub title: String,
    pub icon: SidebarIcon,
    pub unread: u32,
    /// Tiefe in der Ordnerhierarchie (0 = oberste Ebene).
    pub depth: u32,
    /// Schlüssel des Eintrags, unter dem dieser aufklappbar einsortiert ist. Leer = oberste
    /// Ebene. Eigene Ordner hängen unter ihrem Elternordner, sonst unter dem Posteingang,
    /// damit die Seitenleiste zugeklappt ruhig bleibt.
    pub parent_key: String,
    /// Farbe (#RRGGBB) für Konto- und Kategorieeinträge, sonst leer.
    pub color: String,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct SidebarSection {
    pub title: String,
    /// Kontofarbe (#RRGGBB) bei Konto-Abschnitten, sonst leer.
    pub color: String,
    pub items: Vec<SidebarItem>,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct Category {
    pub name: String,
    pub color: String,
}

/// Eine Zeile in der Nachrichtenliste.
#[derive(Debug, Clone, uniffi::Record)]
pub struct MessageRow {
    pub id: i64,
    pub account_id: i64,
    pub sender: String,
    pub sender_email: String,
    /// Initialen für den runden Absender-Kreis.
    pub initials: String,
    /// Farbe (#RRGGBB) für den Absender-Kreis, stabil pro Absender.
    pub avatar_color: String,
    pub subject: String,
    pub preview: String,
    pub date_label: String,
    pub timestamp: i64,
    pub unread: bool,
    pub flagged: bool,
    pub answered: bool,
    pub has_attachments: bool,
    pub categories: Vec<Category>,
    /// Zwischenüberschrift in der Liste, z. B. „Heute“ oder „Braucht dich“.
    /// Die Zeilen kommen schon nach Gruppen sortiert.
    pub section: String,
    /// Für den Filter „Wichtig“: markiert oder wartet auf eine Antwort von dir.
    pub important: bool,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct Attachment {
    pub name: String,
    pub mime_type: String,
    pub size_label: String,
}

/// Inhalt eines Anhangs zum Speichern oder Öffnen.
#[derive(Debug, Clone, uniffi::Record)]
pub struct AttachmentData {
    pub name: String,
    pub data: Vec<u8>,
}

/// Eine geöffnete Nachricht.
#[derive(Debug, Clone, uniffi::Record)]
pub struct MessageDetail {
    pub id: i64,
    pub subject: String,
    pub sender: String,
    pub sender_email: String,
    pub initials: String,
    pub avatar_color: String,
    pub to: Vec<String>,
    pub cc: Vec<String>,
    pub date_long: String,
    /// Komplettes HTML-Dokument zum Anzeigen im eingebetteten Browser. Enthält
    /// eine Sicherheitsrichtlinie: keine Skripte, keine Bilder aus dem Internet.
    pub html_document: String,
    pub plain_text: String,
    pub attachments: Vec<Attachment>,
    /// true, wenn die Mail Bilder aus dem Internet laden wollte (blockiert).
    pub remote_content_blocked: bool,
    pub unread: bool,
    pub flagged: bool,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct SyncReport {
    pub accounts_synced: u32,
    pub new_messages: u32,
    /// Ein Eintrag pro Konto, das nicht abgeglichen werden konnte.
    pub errors: Vec<String>,
}

/// Welche Kachel auf dem Homescreen.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum TileKind {
    ImportantToday,
    WaitingForReply,
    Invitations,
    Invoices,
    Newsletters,
    Accounts,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct TileItem {
    /// Nachricht, die beim Klick geöffnet wird (0 = keine).
    pub message_id: i64,
    pub title: String,
    pub subtitle: String,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct HomeTile {
    pub kind: TileKind,
    pub title: String,
    /// Große Zahl oder kurzer Text oben in der Kachel.
    pub headline: String,
    pub caption: String,
    pub items: Vec<TileItem>,
    /// Postfach, das beim Klick auf die Kachel geöffnet wird.
    pub mailbox_key: String,
    /// Zusammenfassung der KI. Leer, solange KI aus ist (Phase 3).
    pub ai_summary: String,
    /// Akzentfarbe der Kachel (#RRGGBB).
    pub accent: String,
}

/// Eine Karte in einer Spalte der Startseite: eine Mail, die etwas von dir will.
#[derive(Debug, Clone, uniffi::Record)]
pub struct HomeCard {
    pub message_id: i64,
    pub sender: String,
    pub time: String,
    pub title: String,
    /// Ein bis zwei Zeilen Inhalt.
    pub line: String,
}

/// Spalte der Startseite, z. B. „Braucht deine Antwort“.
#[derive(Debug, Clone, uniffi::Record)]
pub struct HomeColumn {
    pub title: String,
    pub accent: String,
    /// Postfach, das „Alle anzeigen“ öffnet.
    pub mailbox_key: String,
    /// Gesamtzahl (es werden nur die ersten Karten mitgeliefert).
    pub count: u32,
    pub cards: Vec<HomeCard>,
    /// Text, wenn die Spalte leer ist.
    pub empty_text: String,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct HomeScreen {
    /// „Guten Abend, Kai“
    pub greeting: String,
    pub date_label: String,
    /// Der Tag in zwei, drei Sätzen.
    pub brief: String,
    pub columns: Vec<HomeColumn>,
    pub tiles: Vec<HomeTile>,
    pub ai_enabled: bool,
    /// Kleiner Hinweis ganz unten: woher die Texte kommen.
    pub note: String,
}
