# Fahrplan für Mail42

Stand: 01.12.2026. Reihenfolge von Kai so freigegeben. Was fertig ist, steht im README.

## 1. Grundfunktionen (läuft)

1. **Aufräumen:** Löschen, Archivieren, Verschieben, Entf-Taste, mehrere Mails markieren, Rechtsklick-Menü, Rückgängig.
2. **Schreiben:** Neue Mail, Antworten, Allen antworten, Weiterleiten, Anhänge, Entwürfe, Signatur (SMTP).
3. **Komfort:** Mails in Ordner ziehen, Sortieren, Tastenkürzel wie in Outlook, Benachrichtigungen, Drucken.

## 2. Sicherheitsgrundlagen (vor dem Pilot mit den Kollegen)

- Bilder und Tracking aus dem Internet sind standardmäßig blockiert, pro Absender freischaltbar. Eingebaut.
- Phishing-Warnungen: Prüfergebnisse des Servers (SPF, DKIM, DMARC), Links, die woanders hinführen als angezeigt, fremde Absender, die sich als Kollegen ausgeben. Eingebaut.
- Gefährliche Anhänge (ausführbare Dateien, Makros) werden gewarnt oder gesperrt. Ein erster Schutz ist eingebaut: Solche Dateien öffnet Mail42 nicht direkt, PDFs zeigt der eingebaute Betrachter.
- Mails werden abgeschottet und ohne Skripte angezeigt (gibt es schon, siehe ARCHITEKTUR.md).
- Moderne Anmeldung (OAuth2 mit zweitem Faktor) für Microsoft 365 und Google. Eingebaut. Damit sie nutzbar ist, muss die Firma Mail42 einmal beim Anbieter eintragen, siehe ANMELDUNG-MICROSOFT-GOOGLE.md. Mit einem echten Postfach ist sie noch nicht erprobt.
- Signierte App mit sicheren automatischen Updates.
- Updates kommen vom eigenen Server (Strato, dort laufen auch der Mail-MCP und der Leitstand) und werden zentral verwaltet: Kai gibt eine Version frei, die Apps der Kollegen holen sie sich selbst. Jedes Update ist signiert und wird vor dem Einspielen geprüft. Ist der Server nicht erreichbar, läuft die App normal weiter. Schrittweise Freigabe (erst ein Testrechner, dann alle) und Zurückrollen auf die vorige Version. Später über denselben Weg zentrale Vorgaben für alle Arbeitsplätze.

## 3. Verschlüsselung und Datenschutz (direkt danach)

- OpenPGP und S/MIME: Signieren, Verschlüsseln, Schlüssel verwalten, Schlüssel von Kontakten automatisch übernehmen, automatisch verschlüsseln, wenn der Schlüssel des Empfängers bekannt ist, klares Schloss-Symbol.
- Verschlüsselter lokaler Speicher.
- Regeln für die KI: verschlüsselte oder vertrauliche Mails gehen nur an eine lokale KI.
- Zentrale Vorgaben für die Firma.
- Absturzberichte ohne Mail-Inhalte.

## 4. Gemeinsame Postfächer (z. B. info@)

- Kategorien und Bearbeitungsstand liegen auf dem Server (IMAP-Schlagwörter, bei Exchange Kategorien), damit alle dasselbe sehen. Der Kern speichert Kategorien bereits so.
- „In Bearbeitung von …“, Zuweisen, Schutz vor doppelten Antworten.
- Live-Anzeige „Simone hat die Mail gerade offen“ über einen kleinen Echtzeit-Dienst auf dem eigenen Server, mit IMAP-Markierung als Rückfall.

## Komfort und KI (von Kai am 01.12.2026 bestellt: alle)

Reihenfolge: erst, was ohne KI auskommt und jeden Tag hilft, dann die KI.

1. Anhang-Übersicht: alle Anhänge eines Postfachs auf einen Blick.
2. Abmelden von Newslettern mit einem Klick.
3. Textbausteine für häufige Antworten. Eingebaut (Windows): Knopf „Textbaustein“ beim Schreiben, Verwaltung in den Einstellungen.
4. Senden rückgängig (ein paar Sekunden Bedenkzeit) und später senden. Eingebaut (Windows): Bedenkzeit einstellbar, Uhr-Knopf im Schreibfenster, Seite „Geplant“. Gesendet wird, solange Mail42 läuft, sonst beim nächsten Start.
5. Erinnern (Mail verschwindet und kommt zum gewählten Zeitpunkt wieder) und Nachfassen (Hinweis, wenn auf eine gesendete Mail keine Antwort kam).
6. Termin-Erkennung: Datum in der Mail erkennen und als Termin anbieten.
7. KI-Knopf: lokale KI oder Claude, jederzeit abschaltbar. Zusammenfassen und Antwortvorschläge. Vertrauliche Mails gehen nur an die lokale KI.

Die Mac-App zieht jeweils nach.

## Auftrag vom 01.12.2026 abends (Kai: „bau alle ein heute Nacht“)

In dieser Reihenfolge, vor den übrigen Komfortfunktionen:

1. Kalender und Kontakte, schick und clean im Leitstand-Stil. Kalender aus Exchange/Microsoft 365, Google und CalDAV, Termine aus Mails mit einem Klick eintragen, Einladungen annehmen und ablehnen. Adressbuch aus Exchange, Google und CardDAV, mit Autovervollständigung beim Schreiben.
2. Schnellaktionen in der Liste beim Überfahren: Archivieren, Löschen, Erinnern.
3. Fokus-Posteingang: Wichtiges oben, Newsletter und Werbung in einem eigenen Bereich, abschaltbar.
4. Suche mit Filtern (Absender, Anhang, Zeitraum, Konto).
5. Abwesenheitsnotiz direkt aus Mail42.
6. „Auftrag aus Mail“: eine Kundenmail mit einem Klick an den Leitstand oder ES Office übergeben. Fehlt eine Schnittstelle, vorbereiten und dokumentieren, was gebraucht wird.

Ausdrücklich nicht: Tastenkürzel wie in Outlook und Lesebestätigung.

Stand 02.12.2026 früh:

- Kalender und Kontakte: Monatsansicht, Termine, Einladungen zu- und absagen, Termin aus Mail, Adressbuch. Abgleich mit Servern über CalDAV und CardDAV (Nextcloud, mailbox.org, Posteo, Synology …), geprüft gegen einen Testserver. Google- und Microsoft-365-Kalender fehlen noch (brauchen eigene Anmeldung und ein echtes Postfach zum Testen). Geänderte Einzeltermine einer Serie vom Server werden gezeigt, lassen sich aber noch nicht bearbeiten.
- Schnellaktionen an der Zeile (Archivieren, Zurückstellen, Löschen) und „Zurückgestellt“ in der Seitenleiste. Zurückstellen gilt bisher nur auf diesem Gerät.
- Fokus-Posteingang: Wichtiges oben, Newsletter und Werbung unter „Sonstige“, im Ansicht-Menü abschaltbar.
- Suche mit Filtern: Mit Anhang, Zeitraum, Absender, Konto. Wer mag, tippt `von:`, `hat:anhang`, `seit:7`, `ist:ungelesen`.
- Abwesenheitsnotiz: liegt auf dem Mailserver (ManageSieve), geprüft gegen einen Dovecot-Testserver ohne Verschlüsselung; der verschlüsselte Weg ist gebaut, aber noch nicht gegen einen echten Server gelaufen. Bei Google und Microsoft 365 verweist Mail42 auf das Webmail.
- Auftrag aus Mail: siehe docs/AUFTRAG-AUS-MAIL.md. Kopieren für ES Office geht sofort, der Leitstand braucht eine Annahmestelle.
- Einstellungen in Normal und Pro.

## Entscheidungen zu Updates (Kai, 01.12.2026)

- Den Update-Ordner auf dem Strato-Server richten wir ein.
- Vorerst keine Code-Signing-Zertifikate.
- Der Schlüssel für Updates wird bei Kai erzeugt und bleibt bei Kai (siehe UPDATES.md).

## Außerdem geplant

Echte KI-Anbindung (Claude oder lokale KI, abschaltbar), Anbindung des firmeneigenen Mail-Servers (Vorlagen, Kontakte, geplantes Senden), Exchange/Microsoft 365, sofortige Zustellung (IMAP IDLE), Mac-App, später Android und iOS.

## KI-Knopf (02.12.2026)

Eingebaut (Windows, Kern): Oben rechts unter „KI“ gibt es „Mail zusammenfassen“ und „Antwort vorschlagen“ für die offene Mail. Der Vorschlag lässt sich in ein Antwortfenster übernehmen. In den Einstellungen (Pro, „KI“) wählt man den Anbieter und trägt die Verbindung ein:

- Eigene KI im Firmennetz: Adresse und Modell, über die verbreitete Chat-Schnittstelle (`…/v1/chat/completions`, z. B. Ollama oder LM Studio). Die Mail bleibt im Haus.
- Claude: eigener Schlüssel von Anthropic. Nur die eine Mail, zu der gefragt wird, geht raus.

Schlüssel liegen im Schlüsselbund von Windows. Ist die KI aus, verlässt keine Mail das Gerät. Das Beispielkonto zeigt nur einen Beispieltext.

Offen: Noch gegen keine echte KI gelaufen (dafür braucht es die Adresse der eigenen KI oder einen Claude-Schlüssel). „Vertrauliche Mails nur an die lokale KI“ ist noch nicht eingebaut, weil es noch keine Kennzeichnung für vertrauliche Mails gibt.

## Gemeinsame Postfächer, erster Schritt (02.12.2026)

Eingebaut (Kern, Windows): Rechtsklick auf eine Mail bietet „Kategorie“ (setzen, wegnehmen, neue anlegen) und „Bearbeitung“ (Ich übernehme, Erledigt, Wieder offen). An der Mail steht dann „In Arbeit · Simone“ oder „Erledigt · Kai“. Wer auf eine Mail antwortet, die jemand anderes bearbeitet, bekommt einen Hinweis. Alles liegt als Schlüsselwort am Server (`m42.stand.…`, `m42.von.…`), der eigene Name steht in den Einstellungen (Pro, „Gemeinsame Postfächer“).

Offen: gegen einen echten Mailserver mit zwei Rechnern erproben; manche Server erlauben keine eigenen Schlüsselwörter. Die Live-Anzeige „hat die Mail gerade offen“ und das Zuweisen an andere fehlen noch.
- Zuweisen (02.12.2026): Rechtsklick, „Bearbeitung“, „Zuweisen an …“. Die Mail steht dann bei allen als „In Arbeit“ mit dem Namen der Kollegin oder des Kollegen. Schon benutzte Namen werden vorgeschlagen.

## Verschlüsselung, erster Schritt (02.12.2026)

- Der Kern kann OpenPGP: Schlüsselpaar erzeugen, öffentliche Schlüssel lesen und prüfen, Mails verschlüsseln und unterschreiben, verschlüsselte Mails öffnen und Unterschriften prüfen (`core/src/pgp.rs`, Bibliothek rPGP, reines Rust).
- Erprobt in beide Richtungen gegen GnuPG 2.4 (Probe von Hand: `cargo test -p mail42-core --lib gnupg -- --ignored`).
- Schlüssel je Konto: anlegen, öffentlichen Teil weitergeben, Sicherung einlesen. Der geheime Teil liegt im Schlüsselbund. Schlüssel von Kontakten aufnehmen und entfernen.
- Lesen: Verschlüsselte Mails (PGP/MIME und PGP-Text im Mailtext) öffnet Mail42 von selbst, prüft die Unterschrift und zeigt ein Schloss. Auf der Platte bleiben sie verschlüsselt.
- Windows: Einstellungen (Pro), Abschnitt „Verschlüsselung“, mit Beispiel-Mail fürs Demo-Postfach.
- Es fehlen: verschlüsselt und unterschrieben senden, Schlüssel aus eingehenden Mails automatisch übernehmen, nur unterschriebene Mails prüfen (PGP/MIME), Sicherung des geheimen Schlüssels in der Oberfläche, S/MIME, Regel für die KI.

## Kalender, Ausbau (03.12.2026)

Der Kalender hat Vorrang (Kai, 03.12.2026), auf allen Plattformen. Die Logik liegt im gemeinsamen Kern, die Oberflächen zeichnen nur.

- Wochen- und Tagesansicht mit Stundenraster: `calendar_week(start, days)` liefert die Tage fertig gelegt (Minuten ab Mitternacht, Spalten bei Überschneidung, ganztägige Termine getrennt).
- Erinnerungen: je Termin Minuten vor Beginn (neue Termine 15), als VALARM im Termin, damit sie auf allen Geräten gelten. `due_reminders`, `reminder_done` (auch „in 5 Minuten noch einmal“). Fremde Erinnerungen vom Server bleiben erhalten, solange man sie nicht ändert.
- Teilnehmer einladen: `save_event_and_invite` verschickt Einladung, Aktualisierung und Absage als Kalendermail (iMIP), `delete_event_and_cancel` sagt beim Löschen ab. Antworten der Teilnehmer landen im eigenen Termin (beim Öffnen der Antwortmail).
- Einzelne Termine einer Serie: `edit_occurrence`, `delete_occurrence`, `edit_series`. Ein geänderter Einzeltermin ersetzt sein Vorkommen (RECURRENCE-ID), ein gelöschter wird ausgelassen (EXDATE).
- Suche: `search_events` in Titel, Ort, Notizen und Teilnehmern; Bevorstehendes zuerst, Serien einmal.
- Erprobt gegen einen echten CalDAV-Server (Radicale, Probe von Hand, siehe `core/src/dav.rs`): Erinnerung, Einzeltermin einer Serie und Auslassung kommen auf einem zweiten Gerät an.

- Einzelne Termine einer Serie mit Teilnehmern: Eine Änderung geht als Aktualisierung nur für dieses Vorkommen raus (RECURRENCE-ID), ein gelöschter Einzeltermin als Absage nur dafür (`delete_occurrence_and_cancel`). Die Teilnehmerliste selbst lässt sich nur an der ganzen Serie ändern.
- Verschieben: `move_event(event_id, start, new_start)` versetzt einen Termin bei gleicher Dauer, bei einer Serie nur das eine Vorkommen; Teilnehmer bekommen die Änderung. Windows: in Woche und Tag mit der Maus ziehen (Viertelstunden, tageweise zur Seite).
- Terminfrage in der Mail (Kai, 03.12.2026): Handelt eine Mail von einem Termin („Haben Sie am 10.12. um 14 Uhr Zeit?“, „nächsten Dienstag um 10“), steht über dem Text eine schmale Leiste mit Tag und Uhrzeit, dem Satz aus der Mail oder einem Hinweis auf eine Überschneidung, und „Eintragen“, „Anpassen“, Kreuz. Der Kern erkennt das ohne KI (`MessageDetail.event_hint`, `enter_event_hint`, `dismiss_event_hint`); Rechnungen, Lieferungen, Newsletter, Rückblicke, Zitate und eigene Mails fragen nicht. Abschalten: Pro-Einstellung „Bei Mails mit einem Termin fragen“ (UiState `event_hints` = 0).
- Google: Kalender und Kontakte kommen über die Anmeldung des Mailkontos (`calendar_accounts`, `connect_account_calendar`), als CalDAV und CardDAV mit dem kurzlebigen Schlüssel statt Passwort. Geprüft mit einem nachgebauten Server, noch nicht mit einem echten Google-Konto.

Es fehlen: Microsoft-365-Kalender (dort gibt es kein CalDAV, es braucht Microsoft Graph und ein echtes Konto zum Testen), Frei/Gebucht-Abfrage, Antworten schon beim Eintreffen der Mail eintragen (bisher beim Öffnen). Einladungen sind bisher nur mit dem Demo-Postfach gelaufen, noch nicht über einen echten Mailserver an Outlook oder Thunderbird.
