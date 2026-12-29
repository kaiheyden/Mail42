# Mail42 fürs iPhone

SwiftUI-App über dem gemeinsamen Rust-Kern, wie die Mac-App. Aussehen und Verhalten richten sich nach Android
(neuester Stand), der Code ist weitgehend von der Mac-App abgeleitet.

## Aufbau

| Ort | Inhalt |
| --- | --- |
| `apps/ios/project.yml` | Xcode-Projekt als XcodeGen-Beschreibung (`xcodegen generate` erzeugt `Mail42.xcodeproj`, nicht eingecheckt) |
| `apps/ios/build-core.sh` | baut den Kern für Gerät und Simulator als `Mail42CoreFFI.xcframework` und erzeugt die Swift-Brücke |
| `apps/ios/Mail42/Sources` | App: `App.swift` (Start, Bildschirmwechsel), `AppModel.swift` (Zustand), je Bildschirm eine Datei |
| `apps/ios/Mail42/Fonts` | Inter, Jost, Space Grotesk (OFL) |
| `apps/ios/tools/make-icon.py` | rendert `Mail42/AppIcon.svg` als 1024er App-Symbol |
| `.github/workflows/ios.yml` | Bau, Bildschirmfotos im Simulator, Upload zu TestFlight |

Der Kern nutzt auf dem iPhone den Schlüsselbund wie auf dem Mac (ein Tresor-Eintrag, `core/src/secrets.rs`).

## Bauen

Nur von Hand (Mac-Minuten): GitHub › Actions › **iPhone** › **Run workflow**, Zweig wählen. Der Lauf

1. baut den Kern und die App für den Simulator,
2. startet die App mit Beispielmails und macht Bildschirmfotos (Artefakt `iphone-bildschirmfotos`,
   zusätzlich verkleinert zwischen `M42SHOT`-Markern im Protokoll),
3. lädt, wenn die vier Secrets unten hinterlegt sind, ein signiertes Archiv zu TestFlight hoch.
   Die Build-Nummer ist 100 + Laufnummer.

Startoptionen für Tests: `--demo`, `--no-intro`, `--theme=light|dark`, `--density=…`, `--fun-mode=serious`,
`--view=list|selection|message|compose|kopf-offen|drawer|settings|bigthought|intro|account|welcome`.

## TestFlight einrichten (einmalig)

Das Entwicklerkonto läuft als Einzelperson auf Andreas Klug. Alles in
[App Store Connect](https://appstoreconnect.apple.com) mit dieser Apple-ID:

1. **App anlegen:** Apps › „+“ › Neue App › Plattform iOS, Name „Mail42“, Sprache Deutsch,
   Bundle-ID `de.klug.mail42` (falls nicht in der Liste: erst unter developer.apple.com › Identifiers anlegen),
   SKU z. B. `mail42`, Vollzugriff.
2. **API-Schlüssel:** Benutzer und Zugriff › Integrationen › App Store Connect API › Teamschlüssel › „+“,
   Name „GitHub Mail42“, Zugriff **Admin** (nötig, damit Xcode die Signatur selbst anlegen darf).
   Die Datei `AuthKey_….p8` gibt es nur einmal zum Herunterladen.
3. **Secrets in GitHub:** Repository › Settings › Secrets and variables › Actions › New repository secret:
   - `APP_STORE_CONNECT_KEY_ID`: Schlüssel-ID aus der Liste
   - `APP_STORE_CONNECT_ISSUER_ID`: Issuer-ID oben über der Liste
   - `APP_STORE_CONNECT_KEY_P8`: kompletter Inhalt der .p8-Datei (mit BEGIN/END-Zeilen)
   - `APPLE_TEAM_ID`: Team-ID von developer.apple.com › Account › Mitgliedschaft
4. **Tester:** in der App unter TestFlight › Interne Tests eine Gruppe anlegen und Personen aus
   „Benutzer und Zugriff“ hinzufügen. Interne Tester brauchen keine Prüfung durch Apple.

Schlüssel und IDs gehören nie ins Repository (es ist öffentlich).

## Exportbestimmungen (Verschlüsselung)

`ITSAppUsesNonExemptEncryption` steht auf `false`: Mail42 nutzt nur übliche, veröffentlichte Verfahren
(TLS über das System, OpenPGP/S/MIME nach offenen Standards) in einer frei erhältlichen App. Das fällt
unter die Ausnahme für Massenmarkt- und Standardverschlüsselung. Vor einer öffentlichen Veröffentlichung im
App Store noch einmal prüfen.

## Offene Punkte vor einer App-Store-Prüfung

Für TestFlight intern nicht nötig, für jede externe Verteilung schon:

- Datenschutzerklärung als Webadresse
- Einwilligung, bevor Mailtext an Claude geht (in den KI-Einstellungen als Hinweis vorhanden)
- Verstecktes Spiel „Keine Panik“ in der App-Beschreibung erwähnen
- Testpostfach mit Zugangsdaten für Apples Prüfer

## Noch nicht auf dem iPhone

Kalender, Spiel, Kontakte, Deep Thought mit Firmen-MCP, Anhänge ablegen (Google Drive, Ordner über die Dateien-App, Nextcloud · HiDrive), Mitteilungen bei neuer Mail, Anmeldung mit Google/Microsoft
ohne eingetragene App-Kennung. Reihenfolge wie auf Android.
