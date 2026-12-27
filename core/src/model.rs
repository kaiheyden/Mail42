//! Datensätze, die die Oberflächen anzeigen. Sie sind bewusst „fertig für die
//! Anzeige“ (Datum schon formatiert, Absendername schon gewählt), damit die
//! Windows- und die Mac-App dieselbe Logik nicht zweimal schreiben müssen.

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AccountKind {
    Imap,
    Demo,
}

/// Woher Mail42 seine Updates holt, für die Einstellungen.
#[derive(Debug, Clone, uniffi::Record)]
pub struct UpdateSetup {
    /// Adresse des Ordners auf dem eigenen Server, leer = keine Updates.
    pub url: String,
    /// „stabil“ (alle) oder „test“ (Testrechner, bekommt Freigaben zuerst).
    pub channel: String,
    /// Falsch, wenn diese App ohne den Schlüssel der Firma gebaut wurde. Dann gibt es keine Updates.
    pub available: bool,
}

/// Ergebnis der Suche nach einem Update.
#[derive(Debug, Clone, uniffi::Record)]
pub struct UpdateInfo {
    /// Wahr, wenn eine andere Version freigegeben ist als die laufende.
    pub install: bool,
    pub version: String,
    /// Was neu ist.
    pub notes: String,
    /// Fertiger Satz für die Anzeige.
    pub message: String,
}

/// Anbieter, bei denen man sich im Browser anmeldet statt ein Passwort einzutippen.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum OAuthProvider {
    Microsoft,
    Google,
}

/// Ob die Anmeldung über einen Anbieter eingerichtet ist, für die Einstellungen.
#[derive(Debug, Clone, uniffi::Record)]
pub struct OAuthSetup {
    pub provider: OAuthProvider,
    /// „Microsoft“ oder „Google“
    pub name: String,
    /// Eine selbst eingetragene Kennung (Pro). Leer = die eingebaute gilt, falls es eine gibt.
    pub client_id: String,
    /// Nur Google: das selbst eingetragene Clientgeheimnis.
    pub client_secret: String,
    pub needs_secret: bool,
    /// Mail42 bringt für diesen Anbieter eine Kennung mit: Anmelden geht auch ohne Eintrag.
    pub built_in: bool,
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
    /// Anzeigename des Kontos in der App: der Anbieter („Google“) oder ein selbst gewählter Name („Klug“).
    pub label: String,
    /// Pfad zu einem Logo-Bild, leer = keins.
    pub logo: String,
    /// Name der Person, so wie er beim Senden als Absender erscheint.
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
    /// Übersicht aller Anhänge.
    Attachment,
    /// Mails, die zu einem späteren Zeitpunkt gesendet werden.
    Scheduled,
    /// Der Kalender.
    Calendar,
    /// Das Adressbuch.
    Contacts,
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
    /// Konto dieses Abschnitts, 0 bei allgemeinen Abschnitten.
    pub account_id: i64,
    /// Logo des Kontos (Pfad zu einem Bild), leer = keins.
    pub logo: String,
    /// Kontofarbe (#RRGGBB) bei Konto-Abschnitten, sonst leer.
    pub color: String,
    pub items: Vec<SidebarItem>,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct Category {
    pub name: String,
    pub color: String,
}

/// Zahlen einer ganzen Liste, auch wenn die App erst einen Teil geladen hat (`list_counts`).
#[derive(Debug, Clone, uniffi::Record)]
pub struct ListCounts {
    /// Mails in der Liste (höchstens 5000, wie `messages`).
    pub total: u32,
    /// Newsletter und Werbung, nicht angeheftet („Sonstige“). 0 außerhalb des Fokus-Posteingangs.
    pub bulk: u32,
    /// Angeheftete oder markierte Mails.
    pub pinned: u32,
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
    /// Fokus-Posteingang: Newsletter oder Werbung, gehört in den Bereich „Sonstige“.
    /// Nur im Eingang gesetzt und nur, solange der Fokus-Posteingang an ist.
    pub bulk: bool,
    /// Kennung der Unterhaltung: Mails mit derselben Kennung gehören zusammen (Antworten aufeinander).
    pub thread_id: String,
    /// Angeheftet: steht oben in der Liste. Liegt auf dem Server, gilt auf allen Geräten.
    pub pinned: bool,
    /// Bearbeitungsstand, für gemeinsame Postfächer. Liegt auf dem Server, alle sehen dasselbe.
    pub work_state: WorkState,
    /// Wer die Mail bearbeitet oder erledigt hat. Leer = niemand.
    pub handler: String,
    /// Ob man selbst diese Person ist.
    pub handled_by_me: bool,
    /// Kennungen der Filter-Chips, in die diese Mail gehört (siehe `list_chips`).
    pub chips: Vec<String>,
    /// Geht an eine der eigenen Adressen des Kontos (Reiter „An mich“). Ohne Auswahl im Konto immer wahr.
    pub to_me: bool,
    /// Wo die Mail liegt, z. B. „Gesendet · Klug“. Nur bei der Suche „Überall“ gefüllt, sonst leer.
    #[uniffi(default = "")]
    pub place: String,
    /// Ein Anhang dieser Mail ist abgelegt (Drive oder Ordner): kleine Wolke mit Haken statt Büroklammer.
    #[uniffi(default = false)]
    pub filed: bool,
}

/// Stand des Volltext-Suchindex (Kai, 12.12.2026: „Mail-Index wird erstellt …“).
#[derive(Debug, Clone, uniffi::Record)]
pub struct SearchIndexState {
    /// Mails im Index.
    pub indexed: u64,
    /// Alle Mails.
    pub total: u64,
    /// Nichts mehr zu tun.
    pub done: bool,
}

/// Eine Empfänger-Adresse in einem Konto und wie oft sie vorkommt (für „Nur Mails an“).
#[derive(Debug, Clone, uniffi::Record)]
pub struct AddressCount {
    pub address: String,
    pub count: u32,
    pub mine: bool,
}

/// Ein Filter-Chip über der Mailliste. „Alle“ ist kein Chip und steht immer zuerst.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ListChip {
    /// „unread“, „important“, „werbung“, „rechnungen“, „bestellungen“ oder „eigenN“.
    pub id: String,
    pub name: String,
    /// Vordefiniert: lässt sich ausblenden, aber nicht löschen.
    pub builtin: bool,
    pub visible: bool,
    /// Absender-Adressen oder Domains (z. B. „amazon.de“), die hineingehören.
    pub senders: Vec<String>,
    /// Stichwörter im Betreff (klein geschrieben).
    pub keywords: Vec<String>,
    /// Absender-Adressen oder Domains, die nie hineingehören.
    pub excluded: Vec<String>,
}

/// Bearbeitungsstand einer Mail in einem gemeinsamen Postfach.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, uniffi::Enum)]
pub enum WorkState {
    #[default]
    Open,
    InProgress,
    Done,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct Attachment {
    pub name: String,
    pub mime_type: String,
    pub size_label: String,
}

/// Ein Anhang in der Übersicht aller Anhänge, mit der Mail, in der er steckt.
#[derive(Debug, Clone, uniffi::Record)]
pub struct AttachmentEntry {
    pub message_id: i64,
    /// Stelle des Anhangs in seiner Mail, für [`MailEngine::attachment`].
    pub index: u32,
    pub name: String,
    pub mime_type: String,
    pub size_label: String,
    /// Grobe Sorte für Filter und Symbol: `pdf`, `image`, `document` oder `other`.
    pub kind: String,
    /// Absender (in „Gesendet“: „An: …“).
    pub sender: String,
    pub subject: String,
    pub date_label: String,
    pub timestamp: i64,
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
    /// Aufgeräumte Ansicht für Antwortketten: neue Nachricht oben, Signatur und Verlauf eingeklappt.
    /// Leer, wenn die Mail keinen Verlauf hat. Nur Anzeige; Antworten zitieren das Original.
    pub clean_document: String,
    pub plain_text: String,
    pub attachments: Vec<Attachment>,
    /// true, wenn die Mail Bilder aus dem Internet laden wollte (blockiert).
    pub remote_content_blocked: bool,
    /// true, wenn Bilder aus dem Internet für diese Mail geladen wurden (einmalig oder weil dem Absender vertraut wird).
    pub remote_content_loaded: bool,
    /// Dem Absender wird vertraut: seine Bilder laden immer.
    pub sender_trusted: bool,
    /// Warnungen vor Täuschung (gefälschter Absender, Links, die woanders hinführen). Leer, wenn nichts auffällt.
    pub warnings: Vec<String>,
    pub unread: bool,
    pub flagged: bool,
    /// Ob und wie sich dieser Newsletter abbestellen lässt.
    pub unsubscribe: UnsubscribeWay,
    /// Die Termineinladung in dieser Mail, wenn sie eine enthält.
    pub invitation: Option<Invitation>,
    /// Die Mail handelt von einem Termin: die Frage, ob er in den Kalender soll. Sonst `None`.
    pub event_hint: Option<EventHint>,
    /// Zur Terminfrage: den Absender als Kontakt speichern? `None`, wenn er schon im Adressbuch steht
    /// oder die Frage weggeklickt wurde.
    pub contact_hint: Option<ContactHint>,
    /// Verschlüsselung und Unterschrift dieser Mail.
    pub protection: Protection,
}

/// Schutz einer Mail, für das Schloss-Symbol.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct Protection {
    /// Die Mail kam verschlüsselt an.
    pub encrypted: bool,
    /// false, wenn sie sich nicht öffnen ließ (dann steht der Grund in `note`).
    pub readable: bool,
    /// Die Mail ist unterschrieben.
    pub signed: bool,
    /// „Name <adresse>“ aus dem Schlüssel, wenn die Unterschrift geprüft und gültig ist. Sonst leer.
    pub signer: String,
    /// Ein Satz für die Anzeige. Leer bei gewöhnlichen Mails.
    pub note: String,
}

/// Wie sich ein Newsletter abbestellen lässt (aus seinen Kopfzeilen).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum UnsubscribeWay {
    /// Die Mail bietet keine Abmeldung an.
    None,
    /// Abmeldung mit einem Klick, ohne Webseite.
    OneClick,
    /// Mail42 schickt eine Abmelde-Mail.
    Mail,
    /// Es gibt nur eine Abmeldeseite; die App öffnet sie im Browser.
    Web,
    /// Von diesem Absender wurde schon abgemeldet.
    Done,
}

/// Ein Textbaustein für häufige Antworten. Platzhalter im Text: `{vorname}`, `{name}`, `{datum}`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TextSnippet {
    /// Leer bei einem neuen Baustein.
    pub id: String,
    pub title: String,
    pub text: String,
}

/// Ergebnis von [`crate::MailEngine::unsubscribe`].
#[derive(Debug, Clone, uniffi::Record)]
pub struct UnsubscribeOutcome {
    /// Kurzer Satz für die Meldung.
    pub message: String,
    /// Nicht leer: Diese Abmeldeseite soll die App im Browser öffnen.
    pub open_url: String,
}

/// Ergebnis von Löschen, Archivieren oder Verschieben.
#[derive(Debug, Clone, uniffi::Record)]
pub struct MoveOutcome {
    /// Die tatsächlich bewegten Nachrichten (für „Rückgängig“).
    pub ids: Vec<i64>,
    /// Kurzer Satz für die Meldung, z. B. „3 Mails gelöscht“.
    pub message: String,
    /// So viele Sekunden lässt sich die Aktion sicher zurücknehmen.
    pub undo_seconds: u32,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct SyncReport {
    pub accounts_synced: u32,
    pub new_messages: u32,
    /// Ein Eintrag pro Konto, das nicht abgeglichen werden konnte und bei dem man etwas tun muss
    /// (Passwort, Anmeldung abgelaufen, Einstellungen).
    pub errors: Vec<String>,
    /// Konten, die gerade nur nicht erreichbar waren (Netz weg, Server kurz still). Die Oberfläche
    /// meldet das erst, wenn es länger so bleibt.
    pub offline: Vec<String>,
}

/// Eine Karte in einer Spalte der Startseite: eine Mail, die etwas von dir will.
#[derive(Debug, Clone, uniffi::Record)]
pub struct HomeCard {
    pub message_id: i64,
    /// Konto der Mail (für das kleine Konto-Zeichen und das Blättern je Konto).
    pub account_id: i64,
    pub sender: String,
    pub time: String,
    pub title: String,
    /// Ein bis zwei Zeilen Inhalt.
    pub line: String,
}

/// Größe einer Kachel: klein (nur Zahl), mittel (kurze Liste), groß (Liste mit Vorschau).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum HomeSize {
    Small,
    Medium,
    Large,
}

/// Eine Kachel der Startseite. Ein Klick öffnet ihr Postfach.
#[derive(Debug, Clone, uniffi::Record)]
pub struct HomeWidget {
    /// Art der Kachel, z. B. `reply` oder `unread`.
    pub kind: String,
    pub title: String,
    pub size: HomeSize,
    pub mailbox_key: String,
    /// Gesamtzahl (es werden nur die ersten Karten mitgeliefert).
    pub count: u32,
    /// Leer bei kleinen Kacheln.
    pub cards: Vec<HomeCard>,
    /// Text, wenn die Kachel nichts zu zeigen hat.
    pub empty_text: String,
    /// Kurze Zeile unter der Zahl, z. B. „12 ungelesen“ oder „seit 4 Tagen · Hausverwaltung · Zugang“.
    pub hint: String,
    /// Initialen der ersten Absender für die kleinen Kreise der großen Kachel.
    pub faces: Vec<String>,
    /// „Andreas Klug, Petra Weiß und 1 weitere“
    pub people: String,
    /// Was die Zahl zählt, z. B. „Mails brauchen dich“.
    pub caption: String,
    /// Pfad zu einem selbst gewählten Bild oder Logo für diese Kachel; leer ohne Bild.
    pub image: String,
}

/// Ein Fach unter „Alles andere“ auf der Startseite.
#[derive(Debug, Clone, uniffi::Record)]
pub struct HomeChip {
    pub title: String,
    pub count: u32,
    pub mailbox_key: String,
}

/// Eine Kachel, die sich noch hinzufügen lässt.
#[derive(Debug, Clone, uniffi::Record)]
pub struct HomeChoice {
    pub kind: String,
    pub title: String,
}

/// Ein Platz in der selbst gewählten Anordnung der Startseite.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct HomeLayoutItem {
    pub kind: String,
    pub size: HomeSize,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct HomeScreen {
    /// „Guten Abend, Kai“
    pub greeting: String,
    pub date_label: String,
    /// Der Tag in einem Satz.
    pub brief: String,
    /// Die Kacheln in der Reihenfolge, die der Nutzer gewählt hat.
    pub widgets: Vec<HomeWidget>,
    /// Kacheln, die gerade nicht auf der Seite liegen.
    pub available: Vec<HomeChoice>,
    /// „Alles andere“: Kategorien und Newsletter mit Anzahl.
    pub chips: Vec<HomeChip>,
    pub ai_enabled: bool,
    /// Kleiner Hinweis ganz unten: woher die Texte kommen.
    pub note: String,
}

// ---------- Schreiben ----------

/// Antworten für den Signatur-Assistenten: „Wer bist du, was machst du?“
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SignatureAnswers {
    /// Grußformel, z. B. „Mit freundlichen Grüßen“.
    pub greeting: String,
    pub name: String,
    /// Funktion, z. B. „Projektleitung“.
    pub role: String,
    pub company: String,
    pub address: String,
    pub phone: String,
    pub mobile: String,
    pub email: String,
    pub website: String,
    /// Pflichtangaben für Geschäftsmails (Geschäftsführung, Registergericht, USt-IdNr.), eine Zeile je Angabe.
    pub legal: String,
}

/// Signatur eines Kontos samt der Antworten, aus denen sie entstanden ist.
#[derive(Debug, Clone, uniffi::Record)]
pub struct AccountSignature {
    pub answers: SignatureAnswers,
    /// Der Text, der unter neuen Mails steht (frei bearbeitbar).
    pub text: String,
    /// Hat dieses Konto eine eigene Signatur? Sonst gilt die allgemeine.
    pub own: bool,
}

/// Wie ein Entwurf entstanden ist.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum DraftKind {
    New,
    Reply,
    ReplyAll,
    Forward,
    /// Ein gespeicherter Entwurf, der ohne die Notizen dieses Geräts wieder geöffnet wurde:
    /// Text und Anhänge kommen aus dem Entwurf selbst, es wird kein Verlauf mehr angehängt.
    Edit,
}

/// Anhang eines Entwurfs: eine Datei vom Computer oder ein Anhang der weitergeleiteten Mail.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct DraftAttachment {
    pub name: String,
    /// Pfad der Datei auf dem Computer. Leer bei Anhängen aus der Ursprungsmail.
    pub path: String,
    /// Nummer des Anhangs in der Ursprungsmail, -1 bei Dateien vom Computer.
    pub original_index: i32,
    pub size_label: String,
}

/// Eine Mail, die gerade geschrieben wird. Die Oberfläche zeigt die Felder an,
/// der Mensch ändert sie, [`crate::MailEngine::send`] verschickt sie.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Draft {
    /// Konto, von dem gesendet wird.
    pub account_id: i64,
    pub kind: DraftKind,
    /// Mail, auf die geantwortet oder die weitergeleitet wird (0 = keine).
    pub original_id: i64,
    /// Empfänger, durch Komma oder Semikolon getrennt.
    pub to: String,
    pub cc: String,
    pub bcc: String,
    pub subject: String,
    /// Der eigene Text (mit Signatur vorbelegt).
    pub body: String,
    pub attachments: Vec<DraftAttachment>,
    /// Kopfzeile des bisherigen Verlaufs, der beim Senden vollständig angehängt wird,
    /// z. B. „Anna Schmidt schrieb am 30. November 2026 um 10:00“. Leer bei neuen Mails.
    pub history_label: String,
    /// Der bisherige Verlauf als Text, nur zur Ansicht.
    pub history_text: String,
    /// Nachricht im Ordner „Entwürfe“, als die dieser Entwurf gespeichert ist (0 = noch nicht gespeichert).
    pub draft_id: i64,
    /// Der eigene Text mit Formatierung (Schrift, fett, Links …) als HTML aus dem Editor; leer = nur `body`.
    /// `body` bleibt immer der reine Text davon (Kai 13.12.2026).
    #[uniffi(default = "")]
    pub body_html: String,
}

/// Ergebnis des Sendens.
#[derive(Debug, Clone, uniffi::Record)]
pub struct SendOutcome {
    /// Kurzer Satz, z. B. „Gesendet an Anna Schmidt“.
    pub message: String,
    /// Hinweis, wenn zwar gesendet wurde, aber etwas Nebensächliches nicht geklappt hat. Sonst leer.
    pub warning: String,
}

/// Eine Mail im Postausgang: Sie geht erst zum Zeitpunkt `due` raus.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct OutboxEntry {
    pub id: i64,
    pub account_id: i64,
    pub to: String,
    pub subject: String,
    /// Unix-Sekunden.
    pub due: i64,
    /// „Heute um 18:00“, „Morgen um 08:00“ oder „gleich“.
    pub due_label: String,
    /// Wahr bei der kurzen Bedenkzeit nach „Senden“, falsch bei „Später senden“.
    pub undo: bool,
    /// Nicht leer: Der letzte Versuch ist gescheitert, Mail42 probiert es wieder.
    pub error: String,
}

/// Ein Vorschlag für „Später senden“.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LaterOption {
    pub label: String,
    /// Unix-Sekunden.
    pub at: i64,
}

/// Ergebnis von [`crate::MailEngine::send_due`].
#[derive(Debug, Clone, Default, uniffi::Record)]
pub struct OutboxReport {
    /// Ein Satz je gesendeter Mail, z. B. „Gesendet an Anna Schmidt“.
    pub sent: Vec<String>,
    /// Ein Satz je gescheiterter Mail. Sie bleibt im Postausgang.
    pub failed: Vec<String>,
    /// So viele Mails warten noch.
    pub waiting: u32,
}

// ---------- Schlaues ----------

/// Vorschlag, eine Mail in einen Ordner zu legen. Verschoben wird erst nach Bestätigung.
#[derive(Debug, Clone, uniffi::Record)]
pub struct FolderSuggestion {
    pub message_id: i64,
    pub sender: String,
    pub subject: String,
    pub date_label: String,
    /// Zielordner (`folder:<id>`).
    pub folder_key: String,
    pub folder_name: String,
    /// Warum dieser Ordner, in einem kurzen Satz.
    pub reason: String,
}

/// Eine bestätigte Verschiebung.
#[derive(Debug, Clone, uniffi::Record)]
pub struct FolderMove {
    pub message_id: i64,
    pub folder_key: String,
}

// ---------- Kalender ----------

/// Wie oft sich ein Termin wiederholt.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RepeatRule {
    None,
    Daily,
    Weekly,
    EveryTwoWeeks,
    Monthly,
    Yearly,
    /// Eine Regel von woanders, die Mail42 anzeigt, aber nicht selbst anbietet. Sie bleibt beim Bearbeiten erhalten.
    Custom,
}

/// Ein Termin an einem bestimmten Tag, fertig beschriftet.
#[derive(Debug, Clone, uniffi::Record)]
pub struct CalendarEvent {
    pub id: i64,
    pub calendar_id: i64,
    pub title: String,
    /// Beginn und Ende dieses Vorkommens als Unix-Zeit.
    pub start: i64,
    pub end: i64,
    pub all_day: bool,
    /// „09:00“, bei ganztägigen Terminen leer.
    pub start_label: String,
    /// „09:00–10:30“ oder „Ganztägig“.
    pub time_label: String,
    /// „Mittwoch, 2. Dezember 2026, 09:00–10:30“.
    pub when_label: String,
    pub location: String,
    pub notes: String,
    /// Farbe des Kalenders als `#RRGGBB`.
    pub color: String,
    pub calendar_name: String,
    /// „Jede Woche“, leer bei einmaligen Terminen.
    pub repeat_label: String,
    pub organizer: String,
    pub attendees: Vec<String>,
    /// `accepted`, `tentative`, `declined` oder leer.
    pub my_status: String,
    /// Gehört zu einer Serie: Beim Öffnen fragen, ob nur dieser Termin oder die ganze Serie gemeint ist.
    pub series: bool,
}

/// Ein Kästchen der Monatsansicht.
#[derive(Debug, Clone, uniffi::Record)]
pub struct CalendarDay {
    /// `2026-12-02`
    pub date_key: String,
    pub day: u32,
    /// false für die grauen Tage des Vor- und Folgemonats.
    pub in_month: bool,
    pub today: bool,
    pub weekend: bool,
    /// Mitternacht dieses Tages (Ortszeit), zum Anlegen eines Termins.
    pub start: i64,
    /// „Mittwoch, 2. Dezember 2026“
    pub label: String,
    pub events: Vec<CalendarEvent>,
}

/// Die Monatsansicht: immer sechs Wochen, Montag bis Sonntag.
#[derive(Debug, Clone, uniffi::Record)]
pub struct CalendarMonth {
    /// „Dezember 2026“
    pub title: String,
    pub year: i32,
    pub month: u32,
    pub prev_year: i32,
    pub prev_month: u32,
    pub next_year: i32,
    pub next_month: u32,
    /// „Mo“ bis „So“
    pub weekdays: Vec<String>,
    /// Die Kalenderwochen der sechs Zeilen.
    pub weeks: Vec<u32>,
    /// 42 Tage.
    pub days: Vec<CalendarDay>,
}

/// Ein Termin mit Uhrzeit in der Wochen- oder Tagesansicht, fertig auf seinen Platz gelegt.
#[derive(Debug, Clone, uniffi::Record)]
pub struct TimedEvent {
    pub event: CalendarEvent,
    /// Minuten ab Mitternacht dieses Tages (0 bis 1440). Reicht der Termin über den Tag hinaus, ist er hier beschnitten.
    pub start_minute: u32,
    /// Immer mindestens 15 Minuten nach `start_minute`, damit auch kurze Termine zu sehen sind.
    pub end_minute: u32,
    /// Überschneiden sich Termine, stehen sie nebeneinander: Spalte (ab 0) und Zahl der Spalten.
    pub lane: u32,
    pub lanes: u32,
}

/// Ein Tag der Wochen- oder Tagesansicht.
#[derive(Debug, Clone, uniffi::Record)]
pub struct WeekDay {
    /// `2026-12-02`
    pub date_key: String,
    pub day: u32,
    /// „Mo“ bis „So“
    pub weekday: String,
    /// „Mittwoch, 2. Dezember 2026“
    pub label: String,
    pub today: bool,
    pub weekend: bool,
    /// Mitternacht dieses Tages (Ortszeit).
    pub start: i64,
    /// Ganztägige und mehrtägige Termine, für die Zeile über dem Stundenraster.
    pub all_day: Vec<CalendarEvent>,
    /// Termine mit Uhrzeit, nach Beginn sortiert.
    pub timed: Vec<TimedEvent>,
}

/// Die Wochen- oder Tagesansicht: ein bis sieben Tage mit Stundenraster.
#[derive(Debug, Clone, uniffi::Record)]
pub struct CalendarWeek {
    /// „30. Nov. – 6. Dez. 2026“, bei einem Tag „Donnerstag, 3. Dezember 2026“.
    pub title: String,
    /// Kalenderwoche des ersten Tages.
    pub week: u32,
    /// Zum Blättern: Mitternacht des ersten Tages davor und danach.
    pub prev_start: i64,
    pub next_start: i64,
    pub days: Vec<WeekDay>,
    /// Das Raster zeigt immer alle 24 Stunden. Dies ist der Bereich, der beim Öffnen ohne Rollen zu sehen
    /// sein soll: 7 bis 19 Uhr, erweitert um frühere und spätere Termine.
    pub first_minute: u32,
    pub last_minute: u32,
    /// Die Uhrzeit jetzt in Minuten ab Mitternacht, für die Linie am heutigen Tag.
    pub now_minute: u32,
}

/// Inhalt des Widgets auf dem Handy-Startbildschirm: Ungelesene und die nächsten Termine.
#[derive(Debug, Clone, uniffi::Record)]
pub struct WidgetSummary {
    pub unread: u32,
    /// Die neuesten ungelesenen Mails (höchstens vier).
    pub mails: Vec<HomeCard>,
    /// Die nächsten Termine (höchstens fünf).
    pub events: Vec<WidgetEvent>,
    /// „Freitag, 11. Dezember“
    pub today: String,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct WidgetEvent {
    /// „Heute“, „Morgen“ …
    pub day: String,
    /// „10:00“ oder „ganztägig“
    pub time: String,
    pub title: String,
    /// Farbe des Kalenders als `#RRGGBB`.
    pub color: String,
    pub location: String,
    /// Ende „11:30“, leer bei ganztägigen Terminen.
    pub end: String,
}

/// Ein Tag in der Liste „Als Nächstes“.
#[derive(Debug, Clone, uniffi::Record)]
pub struct AgendaDay {
    /// „Heute“, „Morgen“, „Freitag, 4. Dezember“
    pub title: String,
    pub date_key: String,
    pub events: Vec<CalendarEvent>,
}

/// Die Frage über einer Mail, die von einem Termin handelt: „Soll das in den Kalender?“
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct EventHint {
    /// „Terminanfrage“, „Termin“ oder, wenn schon erledigt, „Im Kalender eingetragen“.
    pub headline: String,
    /// „Dienstag, 8. Dezember 2026, 10:00–11:00“.
    pub when_label: String,
    /// Der Satz aus der Mail, in dem der Termin steht.
    pub quote: String,
    /// „Überschneidet sich mit Team-Runde (09:00–09:30)“. Leer, wenn da noch nichts im Kalender steht.
    pub conflict: String,
    /// Der Termin steht schon im Kalender: Dann gibt es nur noch „Öffnen“.
    pub entered: bool,
    /// Der eingetragene Termin (sonst 0).
    pub event_id: i64,
    /// Der Vorschlag, fertig zum Speichern oder zum Anpassen im Termin-Dialog.
    pub draft: EventDraft,
    /// Anfrage ohne festes Datum (z. B. „Können Sie für eine Begehung vorbeikommen?“). Dann steht im
    /// Vorschlag nur ein Platzhalter (nächster Werktag, 9 Uhr): Die Apps öffnen gleich den Termin-Dialog.
    pub undated: bool,
}

/// Kai, 07.12.2026: Geht es in der Mail um einen Termin, fragt Mail42 auch, ob der Absender als Kontakt
/// gespeichert werden soll. Name, Firma, Telefon und Anschrift kommen aus Mail und Signatur.
#[derive(Debug, Clone, uniffi::Record)]
pub struct ContactHint {
    /// Der Vorschlag, fertig zum Speichern (id 0) oder zum Anpassen.
    pub contact: Contact,
    /// „Max Müller · Bau Schmidt GmbH · 0171 2345678“.
    pub summary: String,
    /// Der Kontakt als vCard 3.0, zum Teilen oder Speichern als .vcf-Datei.
    pub vcard: String,
    /// Über diese Frage schon gespeichert: der Kontakt (sonst 0).
    pub saved_id: i64,
}

/// Ein Termin beim Anlegen oder Bearbeiten.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct EventDraft {
    /// 0 = neuer Termin.
    pub id: i64,
    pub calendar_id: i64,
    pub title: String,
    /// Unix-Zeit. Ganztägig: irgendein Zeitpunkt am ersten und am letzten Tag.
    pub start: i64,
    pub end: i64,
    pub all_day: bool,
    pub location: String,
    pub notes: String,
    pub repeat: RepeatRule,
    /// Erinnerung so viele Minuten vor Beginn; -1 = keine.
    pub reminder_minutes: i32,
    /// Wer eingeladen ist. Neue Einträge brauchen nur die Mailadresse.
    pub attendees: Vec<Attendee>,
    /// false, wenn jemand anderes eingeladen hat: Dann ist die Liste nur zum Ansehen.
    pub can_invite: bool,
    /// Wer eingeladen hat, wenn man es nicht selbst war. Sonst leer.
    pub organizer: String,
    /// Ungleich 0: Das ist ein einzelner Termin einer Serie (ihre Nummer; -1, wenn sie fehlt). Wiederholung
    /// und Kalender lassen sich dann nur an der Serie ändern.
    pub series_id: i64,
    /// Bei einem einzelnen Termin einer Serie: das Vorkommen, das er ersetzt.
    pub occurrence: i64,
}

/// Jemand, der zu einem Termin eingeladen ist.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Attendee {
    pub name: String,
    pub email: String,
    /// `accepted`, `tentative`, `declined` oder leer (noch keine Antwort).
    pub status: String,
    /// „Zugesagt“, „Vielleicht“, „Abgesagt“, „Noch keine Antwort“
    pub status_label: String,
}

/// Ein Eintrag der Auswahl „Erinnerung“ im Termin.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ReminderChoice {
    pub minutes: i32,
    /// „Keine“, „Zum Beginn“, „15 Minuten vorher“
    pub label: String,
}

/// Eine fällige Erinnerung an einen Termin.
#[derive(Debug, Clone, uniffi::Record)]
pub struct Reminder {
    pub event_id: i64,
    /// Beginn dieses Vorkommens; zusammen mit `event_id` die Kennung der Erinnerung.
    pub start: i64,
    pub title: String,
    /// „Donnerstag, 3. Dezember 2026, 09:00–10:30“
    pub when_label: String,
    pub location: String,
    /// Farbe des Kalenders als `#RRGGBB`.
    pub color: String,
    /// „in 15 Minuten“, „jetzt“, „seit 10 Minuten“
    pub distance: String,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct CalendarInfo {
    pub id: i64,
    pub name: String,
    pub color: String,
    pub visible: bool,
    /// true, wenn der Kalender von einem Server kommt.
    pub remote: bool,
    /// „Auf diesem Gerät“ oder der Name der Verbindung.
    pub source: String,
    /// Hier landen neue Termine.
    pub is_default: bool,
    /// Verbindung, aus der der Kalender kommt (0 = auf diesem Gerät).
    pub source_id: i64,
}

/// Was eine Einladung will.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum InviteKind {
    /// Einladung, auf die man antworten kann.
    Request,
    /// Der Termin wurde abgesagt.
    Cancel,
    /// Jemand hat auf die eigene Einladung geantwortet.
    Reply,
    /// Nur zur Kenntnis.
    Info,
}

/// Die eigene Antwort auf eine Einladung.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum InviteAnswer {
    Accept,
    Tentative,
    Decline,
    /// Einen abgesagten Termin aus dem Kalender nehmen.
    Remove,
}

/// Die Termineinladung in einer Mail, für die Karte über dem Mailtext.
#[derive(Debug, Clone, uniffi::Record)]
pub struct Invitation {
    pub kind: InviteKind,
    pub title: String,
    /// „Mittwoch, 2. Dezember 2026, 10:00–11:30“
    pub when_label: String,
    /// „Jede Woche“, leer bei einmaligen Terminen.
    pub repeat_label: String,
    pub location: String,
    pub organizer: String,
    /// Ein Satz zum Stand: „Du hast zugesagt.“, „Thomas Weber hat zugesagt.“, „Der Termin wurde abgesagt.“ Sonst leer.
    pub status_text: String,
    /// `accepted`, `tentative`, `declined` oder leer.
    pub my_status: String,
    /// Der Termin im Kalender (0 = steht noch nicht drin).
    pub event_id: i64,
    /// Eigene Termine zur selben Zeit, z. B. „Kundentermin (10:00–11:00)“.
    pub conflicts: Vec<String>,
    /// Zusagen, Vielleicht und Absagen anbieten.
    pub can_answer: bool,
    /// „Aus dem Kalender entfernen“ anbieten (abgesagter Termin, der noch drinsteht).
    pub can_remove: bool,
}

// ---------- Kontakte ----------

/// Ein Eintrag im Adressbuch.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Contact {
    /// 0 = neuer Kontakt.
    pub id: i64,
    /// Adressbuch (0 = das übliche).
    pub book_id: i64,
    /// Name für die Liste. Beim Speichern nur nötig, wenn Vor- und Nachname leer sind.
    pub name: String,
    pub first_name: String,
    pub last_name: String,
    pub company: String,
    pub emails: Vec<String>,
    pub phones: Vec<String>,
    /// Anschrift, eine Zeile je Teil: Straße, „PLZ Ort“, Land.
    pub address: String,
    pub notes: String,
    pub initials: String,
    pub avatar_color: String,
    /// Zweite Zeile in der Liste: Firma, sonst die erste Adresse.
    pub subtitle: String,
    /// Buchstabe für die Zwischenüberschrift, „#“ für alles ohne Buchstaben.
    pub section: String,
    pub book_name: String,
}

/// Eine Verbindung zu einem Server mit Kalendern und Adressbüchern (CalDAV, CardDAV).
#[derive(Debug, Clone, uniffi::Record)]
pub struct DavConnection {
    pub id: i64,
    /// Name des Servers.
    pub name: String,
    pub url: String,
    pub username: String,
    /// Mailkonto, über dessen Anmeldung die Verbindung läuft (Google). 0 = eigener Server mit Passwort.
    pub account_id: i64,
    pub calendars: u32,
    pub address_books: u32,
    /// „Abgeglichen vor 3 Minuten“ oder „Noch nicht abgeglichen“.
    pub last_sync_label: String,
    /// Warum der letzte Abgleich gescheitert ist. Sonst leer.
    pub error: String,
}

/// Abwesenheitsnotiz eines Kontos. Sie liegt auf dem Mailserver und antwortet auch, wenn Mail42 aus ist.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct OutOfOffice {
    /// Falsch, wenn dieses Konto die Notiz nicht über Mail42 einstellen kann; `hint` sagt, warum.
    pub supported: bool,
    /// Ein Satz zur Erklärung für die Oberfläche.
    pub hint: String,
    pub active: bool,
    pub subject: String,
    pub text: String,
    /// Erster Tag als `2026-12-20`, leer = ab sofort.
    pub from_day: String,
    /// Letzter Tag als `2027-01-06`, leer = bis zum Abschalten.
    pub until_day: String,
}

/// „Auftrag aus Mail“: Was Mail42 aus einer Kundenmail für einen Auftrag herausgelesen hat.
/// Alles lässt sich vor der Übergabe ändern.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct OrderDraft {
    pub message_id: i64,
    /// Name des Absenders.
    pub customer: String,
    pub company: String,
    pub email: String,
    pub phone: String,
    pub address: String,
    pub subject: String,
    /// Das Anliegen: der Text der Mail ohne zitierte ältere Mails.
    pub text: String,
    /// Wann die Mail kam, zum Lesen („Dienstag, 1. Dezember 2026 um 19:46“).
    pub received: String,
    /// Derselbe Zeitpunkt für Programme (ISO 8601).
    pub received_iso: String,
    /// Kennung der Mail (Message-ID), damit der Leitstand doppelte Übergaben erkennt.
    pub message_header: String,
    /// Namen der Anhänge.
    pub attachments: Vec<String>,
}

/// Wohin „Auftrag aus Mail“ übergibt.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct OrderSetup {
    /// Adresse auf dem eigenen Server, leer = noch nicht eingerichtet.
    pub url: String,
    /// Ob ein Zugangsschlüssel hinterlegt ist (er selbst verlässt den Schlüsselbund nicht).
    pub has_token: bool,
}

/// Womit die KI arbeitet. Schlüssel selbst verlassen den Schlüsselbund nicht.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct AiSetup {
    /// Basisadresse der eigenen KI, z. B. `http://server:11434/v1`. Leer = nicht eingerichtet.
    pub local_url: String,
    /// Name des Modells auf der eigenen KI.
    pub local_model: String,
    pub has_local_key: bool,
    pub has_claude_key: bool,
    pub has_openai_key: bool,
    pub has_gemini_key: bool,
    /// Gewähltes Modell bei OpenAI bzw. Gemini. Leer = noch keins gewählt.
    pub openai_model: String,
    pub gemini_model: String,
    /// Ob der gewählte Anbieter alles hat, was er braucht.
    pub ready: bool,
    /// Ein Satz dazu, was noch fehlt oder wohin die Mails gehen.
    pub hint: String,
}

/// Was die KI zu einer Mail geschrieben hat.
/// Ein Beitrag im Gespräch mit Deep Thought, dem KI-Chat von Mail42.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct AiChatTurn {
    /// true = vom Nutzer, false = Antwort der KI.
    pub from_me: bool,
    pub text: String,
}

/// Die Stimme von Deep Thought.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct VoiceSetup {
    /// „openai“, „elevenlabs“ oder leer (eingebaute Stimme des Geräts).
    pub provider: String,
    /// Stimme beim Anbieter (OpenAI z. B. „onyx“, ElevenLabs die Stimmen-Kennung). Leer = Vorgabe.
    pub voice: String,
    pub has_openai_key: bool,
    pub has_eleven_key: bool,
    /// Satz für die Einstellungen: was gerade spricht und wohin der Text geht.
    pub hint: String,
}

/// Eine Sprechblase in der Chat-Ansicht einer Mailkette.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct ChatBubble {
    /// Die gespeicherte Mail dazu, 0 = nur aus dem zitierten Verlauf bekannt.
    pub message_id: i64,
    /// Wer es geschrieben hat (Name), leer bei eigenen Blasen nicht nötig.
    pub who: String,
    /// Eigene Nachricht (rechts).
    pub mine: bool,
    /// Gekürzt, wenn lang; `more` sagt, ob es mehr gibt.
    pub text: String,
    /// Alles Gesagte (ohne Anrede, Gruß, Signatur, Zitate).
    pub full: String,
    pub more: bool,
    /// „14:32“ oder, aus dem Zitat, „27.11.2026 um 09:14“.
    pub time_label: String,
    /// Datumstrenner: „Heute“, „Gestern“, „Montag, 30. November“. Leer = wie die Blase davor.
    pub day_label: String,
}

/// Die Mailkette als Chat. Gesendet wird trotzdem eine normale Mail an `reply_to`.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct ChatView {
    pub bubbles: Vec<ChatBubble>,
    /// Auf diese Mail antwortet das Feld unten.
    pub reply_to: i64,
    /// Mit wem man schreibt, z. B. „Markus Becker“ oder „Markus, Anna + 2“.
    pub title: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct ReplyOption {
    /// Kurzer Name für den Knopf, z. B. „Termin bestätigen“.
    pub label: String,
    /// Die ganze Antwort mit Anrede und Gruß (ohne Signatur).
    pub text: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct AiAnswer {
    pub text: String,
    /// Wer geantwortet hat, für die Zeile unter dem Text („Claude“, „Eigene KI“, „Beispiel“).
    pub source: String,
    /// Ein Hinweis, z. B. dass die Mail zu lang war und gekürzt wurde. Leer = keiner.
    pub note: String,
    /// Deep Thought möchte etwas tun, das eine Bestätigung braucht (z. B. eine Mail senden).
    /// Leer = nichts. Sonst unverändert an `ai_confirm` geben, wenn der Nutzer „Ja“ sagt.
    pub action: String,
    /// Satz für die Rückfrage, z. B. „Mail jetzt senden an …, Betreff „…“.“
    pub action_text: String,
}

/// Eine Stimme aus dem ElevenLabs-Konto.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct VoiceChoice {
    pub id: String,
    pub name: String,
    /// z. B. „male, british“; leer = keine Angabe.
    pub description: String,
}

/// KI-Zeile für die Mailliste (statt der Vorschau): kurze Einordnung wie im Leitstand.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct ListLine {
    pub id: i64,
    pub text: String,
}

/// KI-aufbereitete Fassung einer Mail zum Lesen; „Original“ zeigt die Mail unverändert.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct AiTidy {
    /// Ein Satz zur Einordnung. Leer = keiner.
    pub gist: String,
    /// Der eigentliche Text, Absätze mit Leerzeile getrennt.
    pub text: String,
    /// „Claude“, „Eigene KI“, „Beispiel“ oder „gemerkt“.
    pub source: String,
    pub note: String,
}

/// Zugang zum Postfach-Server (MCP), über den Deep Thought Mails suchen und lesen kann.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct McpSetup {
    /// Adresse des Servers, leer = nicht eingerichtet.
    pub url: String,
    /// Ob ein Zugangsschlüssel gespeichert ist (der Schlüssel selbst verlässt den Kern nie).
    pub has_token: bool,
    /// Ob Mail42 über die Anmeldung im Browser beim Server angemeldet ist.
    pub signed_in: bool,
}

/// Ein OpenPGP-Schlüssel, wie ihn die Einstellungen zeigen.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PgpKey {
    /// 40 Zeichen, eindeutig für den Schlüssel.
    pub fingerprint: String,
    /// Fingerabdruck in Viererblöcken zum Vorlesen und Vergleichen.
    pub fingerprint_pretty: String,
    /// „Name <adresse>“ aus dem Schlüssel.
    pub user_id: String,
    pub emails: Vec<String>,
    /// Eigener Schlüssel eines Kontos (mit geheimem Teil im Schlüsselbund).
    pub own: bool,
    /// Konto des eigenen Schlüssels, sonst 0.
    pub account_id: i64,
}

/// Ein Vorschlag von Deep Thought für die Startseite, z. B. „Termin aus der Mail von Anna eintragen?“.
/// Entsteht aus festen Regeln im Kern (ohne KI-Kosten).
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct BtSuggestion {
    /// Zum Wegklicken (`dismiss_suggestion`) und um zu merken, worüber schon benachrichtigt wurde.
    pub key: String,
    /// `termin` oder `antwort`.
    pub kind: String,
    /// „Termin eintragen?“
    pub title: String,
    /// „Di 8. Dez., 10:00 · aus der Mail von Anna Schmidt“
    pub detail: String,
    /// Die Mail, um die es geht (0 = keine).
    pub message_id: i64,
    /// Beschriftung der Hauptaktion: „Eintragen“ oder „Antworten“.
    pub action_label: String,
}

/// Das Firmenlogo (BIMI) zu einer Mail: ein PNG auf dem Gerät.
#[derive(Debug, Clone, uniffi::Record)]
pub struct SenderLogo {
    pub message_id: i64,
    pub path: String,
}
