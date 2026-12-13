# Mail42 für den Mac

Die Mac-App nutzt denselben Rust-Kern wie Windows. Die Oberfläche ist SwiftUI und sieht aus wie die Windows-App.

## Herunterladen und installieren

1. Neueste Testversion laden: https://github.com/kaiheyden/mail42/releases/download/testversion-mac/Mail42.dmg
2. Die Datei öffnen und Mail42 auf „Programme“ ziehen.
3. Beim ersten Start: Rechtsklick auf Mail42 › „Öffnen“. Falls macOS das ablehnt:
   Systemeinstellungen › Datenschutz & Sicherheit › bei Mail42 „Dennoch öffnen“.

Der Schritt 3 ist nötig, weil Mail42 noch nicht mit einem Apple-Entwicklerkonto signiert und von Apple
geprüft („notarisiert“) ist. Mit einem Entwicklerkonto (99 € im Jahr) fällt er weg.

Läuft ab macOS 13 (Ventura), auf Apple-Silicon- und Intel-Macs.

## Bauen

Automatisch auf GitHub (`.github/workflows/mac.yml`, macOS-Rechner). Von Hand auf einem Mac mit Xcode und Rust:

```
apps/macos/build.sh
```

Das Skript baut den Kern für beide Prozessoren, erzeugt die Swift-Brücke (`apps/macos/generate-bindings.sh`),
baut die App und legt `apps/macos/dist/Mail42.app` und `apps/macos/dist/Mail42.dmg` ab.

## Aufbau

- `apps/macos/Sources/Mail42/`: Oberfläche (eine Datei je Bereich: Startseite, Liste, Lesebereich, Schreiben, Einstellungen, Dialoge, Fenster, Intro)
- `apps/macos/Sources/Mail42CoreFFI/`: Anbindung an die Kern-Bibliothek
- `apps/macos/tools/uniffi-bindgen/`: Werkzeug, das die Swift-Brücke aus dem Kern erzeugt
- Startoptionen für Tests: `--data-dir=… --demo --view=home|inbox|message|… --theme=light|dark --no-intro --shot=bild.png`

Updates über den eigenen Server laufen wie unter Windows (siehe docs/UPDATES.md), mit eigenen Freigaben `stabil-mac.json`/`test-mac.json` und einer .dmg-Datei. Zum Einspielen beendet sich Mail42, ein kleines Skript tauscht `Mail42.app` aus und startet es wieder (Sources/Mail42/Updater.swift). Die Version ist `0.9.<Laufnummer des Baus>` (1.0 zum Start bei den Kollegen).
