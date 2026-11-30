# Architektur von Mail42

## Grundidee

Ein gemeinsamer **Kern in Rust** macht alles, was ein Mail-Client können muss. Darüber liegt pro Plattform eine **dünne, echte native Oberfläche**: WinUI 3 auf Windows, später SwiftUI auf dem Mac, danach Jetpack Compose (Android) und SwiftUI (iOS). Die Oberflächen rufen den Kern über eine automatisch erzeugte Brücke auf ([UniFFI](https://github.com/mozilla/uniffi-rs)): C# für Windows, Swift für Apple, Kotlin für Android.

```
 Windows (WinUI 3, C#)     Mac (SwiftUI)       Android / iOS (später)
          │                     │                       │
          └──── UniFFI-Brücke ──┴───────────────────────┘
                              │
                     mail42-core (Rust)
   Konten · IMAP-Abgleich · SQLite-Speicher · Suche · Homescreen
   Mail-Darstellung · Datumsformate · Design-Werte · Einstellungen
                              │
            IMAP/SMTP-Server · (später) Exchange/Graph · KI
```

## Was im Kern liegt (und damit auf den Mac übertragbar ist)

| Bereich | Datei | Für die Oberfläche bedeutet das |
|---|---|---|
| Schnittstelle | `core/src/engine.rs` | `MailEngine` mit allen Funktionen, die eine Oberfläche braucht |
| Design-Werte | `core/src/theme.rs` | Farben hell/dunkel, Schriftgrößen, Abstände, Kachelmaße – einmal definiert |
| Einstellungen | `core/src/settings.rs` | Modus, Schrift, Schriftgröße, Dichte, KI an/aus – im Kern gespeichert |
| Seitenleiste | `MailEngine::sidebar` | fertige Abschnitte mit Titeln, Symbol-Art, Zählern |
| Liste | `MailEngine::messages` | fertige Zeilen: Absender, Initialen, Farbe, Datum („Gestern“), Vorschau, Kategorien |
| Lesebereich | `core/src/mime.rs` | komplettes HTML-Dokument mit Sicherheitsregeln (keine Skripte, keine Internetbilder), Dark-Mode-Anpassung |
| Homescreen | `core/src/home.rs` | Kacheln mit Zahlen, Einträgen und Ziel-Postfach; KI-Text folgt in Phase 3 |
| Abgleich | `core/src/imap_sync.rs` | IMAP: Ordner, neue Mails, Gelesen/Markiert in beide Richtungen |
| Passwörter | `core/src/secrets.rs` | Windows-Anmeldeinformationsverwaltung bzw. Mac-Schlüsselbund |
| Demo | `core/src/demo.rs` | Beispielpostfach zum Ausprobieren ohne echtes Konto |

Die Windows-App enthält nur noch: Fensteraufbau (XAML), Übersetzung der Design-Werte in WinUI-Ressourcen (`Services/ThemeService.cs`), Symbole (`Services/Ui.cs`) und das Weiterreichen von Klicks an den Kern.

## Mac-App später

1. `uniffi-bindgen` erzeugt die Swift-Brücke aus demselben Kern (`core/uniffi.toml` hat schon den Modulnamen `Mail42Core`).
2. Der Kern wird für `aarch64-apple-darwin` und `x86_64-apple-darwin` gebaut und als XCFramework eingebunden. Passwörter gehen automatisch in den Mac-Schlüsselbund.
3. Die SwiftUI-Oberfläche baut dieselben drei Bereiche (Seitenleiste, Liste, Lesebereich) und den Homescreen nach und liest Farben und Maße aus `engine.theme(dark:)`.

Neu zu schreiben sind auf dem Mac also nur die Ansichten – Logik, Regeln, Texte und Aussehen kommen aus dem Kern.

## Sicherheit

- Mails werden in einem eingebetteten Browser angezeigt, der keine Skripte ausführt und keine Inhalte aus dem Internet lädt (Content-Security-Policy im Kern, zusätzlich Skripte in WebView2 abgeschaltet). Das verhindert Tracking-Pixel.
- Links öffnen im Standardbrowser, nie im Lesebereich.
- Passwörter liegen im Schlüsselbund des Betriebssystems, nie in der Datenbank.
- Verbindungen standardmäßig per TLS; das Zertifikat prüft das Betriebssystem (damit gelten auch firmeneigene Zertifizierungsstellen aus dem Windows-Zertifikatspeicher).

## Phase 0 – bewusst noch nicht drin

Senden/Antworten (SMTP), Verschieben/Löschen, IMAP IDLE (Push), Exchange/Microsoft 365, Kalender, Verschlüsselung (S/MIME, OpenPGP), KI-Zusammenfassungen, Installer mit Signatur. Diese Punkte folgen in Phase 1 bis 3 laut Konzept.
