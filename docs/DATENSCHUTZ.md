# Datenschutzerklärung für Mail42

Stand: 7. Dezember 2026

Mail42 ist ein E-Mail-, Kalender- und Kontakteprogramm, das auf deinem eigenen Gerät läuft (Windows, Mac, Android, iPhone). Diese Erklärung beschreibt, was mit deinen Daten passiert.

## Kurz gesagt

- Mail42 hat keinen eigenen Server. Deine Mails, Termine und Kontakte gehen nur zwischen deinem Gerät und deinem Mail-Anbieter hin und her (zum Beispiel Google).
- Der Entwickler von Mail42 bekommt deine Daten nicht zu sehen. Es gibt keine Werbung, kein Tracking und keine Analyse.
- Deine Daten werden nicht verkauft und nicht an Dritte weitergegeben.

## Welche Daten Mail42 verarbeitet

- **Zugangsdaten:** Passwörter und Anmelde-Schlüssel (Tokens) liegen verschlüsselt im Schlüsselbund deines Geräts.
- **Mails, Termine, Kontakte:** Mail42 lädt sie von deinem Anbieter, speichert eine Kopie auf deinem Gerät, damit du sie schnell und auch offline lesen kannst, und schickt Änderungen (z. B. gelöscht, verschoben, neuer Termin) an deinen Anbieter zurück.
- **Einstellungen:** bleiben auf deinem Gerät.

## Google-Konten

Wenn du dich mit Google anmeldest, fragt Mail42 diese Berechtigungen an:

- `https://mail.google.com/`: Mails lesen, senden, löschen und ordnen (über IMAP und SMTP)
- `https://www.googleapis.com/auth/calendar`: deine Google-Kalender anzeigen und Termine anlegen, ändern oder löschen (über CalDAV)
- `https://www.googleapis.com/auth/carddav`: deine Google-Kontakte anzeigen und bearbeiten (über CardDAV)

Mail42 nutzt diese Daten nur, um dir in der App deine Mails, Termine und Kontakte zu zeigen und deine Änderungen auszuführen. Die Daten gehen nicht an den Entwickler und an niemand anderen.

Die Nutzung und Weitergabe von Informationen, die Mail42 über Google-APIs erhält, hält sich an die [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), einschließlich der Anforderungen zur eingeschränkten Nutzung (Limited Use).

Du kannst den Zugriff jederzeit unter [myaccount.google.com/permissions](https://myaccount.google.com/permissions) entziehen. Wenn du ein Konto in Mail42 entfernst, löscht Mail42 die lokale Kopie und den Anmelde-Schlüssel auf deinem Gerät.

## KI-Funktionen

KI-Funktionen sind abschaltbar. Wenn du sie einschaltest, schickt Mail42 den Text der betreffenden Mail an den KI-Dienst, den du selbst in den Einstellungen eingetragen hast (zum Beispiel eine eigene, lokale KI oder einen Anbieter mit deinem eigenen Schlüssel). Ohne deine Einstellung wird nichts an eine KI geschickt. Daten aus Google-Konten werden nicht zum Trainieren von KI-Modellen verwendet.

## Kontakt

Fragen zum Datenschutz: über die Issues des Projekts unter [github.com/kaiheyden/mail42](https://github.com/kaiheyden/mail42/issues).

---

# Privacy Policy (English summary)

Mail42 is an on-device mail, calendar and contacts client. It has no backend server of its own; data flows only between your device and your mail provider. The developer never receives your data; there is no advertising, tracking or analytics, and no data is sold or shared.

Google user data (Gmail via IMAP/SMTP, Calendar via CalDAV, Contacts via CardDAV) is used only to display your mail, events and contacts in the app and to carry out the changes you make. Mail42's use and transfer of information received from Google APIs adheres to the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), including the Limited Use requirements. Google user data is not used to train AI models. You can revoke access at any time at myaccount.google.com/permissions.
