# Mail42

E-Mail-Client, der Outlook und Thunderbird im Firmenalltag ersetzen soll: gleiche Kernfunktionen, weniger Ballast, klar und ruhig gestaltet, optional mit KI.

**Stand: Prototyp für Windows.** IMAP-Postfach lesen, Mails löschen, archivieren und verschieben (auch mehrere auf einmal, mit Rückgängig), Mails schreiben, beantworten und weiterleiten mit Anhängen, Startseite im Stil des Klug Leitstands mit frei wählbaren Kacheln (hinzufügen, entfernen, ziehen, Größe, eigenes Bild), Firmenname und Firmenlogo, Dark/Light Mode, Schriften und Dichte einstellbar, Demo-Postfach zum Ausprobieren. Wie es weitergeht, steht in `docs/FAHRPLAN.md`.

## Aufbau

```
core/                 Gemeinsamer Kern in Rust – für alle Plattformen gleich
apps/windows/         Windows-App (WinUI 3, C#) – nur Oberfläche
  Mail42.App/         die App
  Mail42.Bindings/    automatisch erzeugte C#-Brücke zum Kern (UniFFI)
  Mail42.SmokeTest/   prüft, dass C# den Kern aufrufen kann
apps/macos/           (später) Mac-App in SwiftUI auf demselben Kern
docs/ARCHITEKTUR.md   wie die Teile zusammenspielen und was auf den Mac übertragbar ist
```

Alles, was nicht reine Darstellung ist, steckt im Kern: Konten, IMAP-Abgleich, lokaler Speicher, Suche, Homescreen-Kacheln, deutsche Datumsangaben, Darstellung der Mails, **und die Design-Werte** (Farben, Schriften, Abstände in `core/src/theme.rs`). Die Mac-App übernimmt das unverändert.

## Windows-App ausprobieren

Jeder Push baut die App automatisch auf GitHub (Reiter **Actions → Build**). Unten auf der Seite eines Laufs liegt **Mail42-Windows-x64** als ZIP. Entpacken, `Mail42.exe` starten. Da die App noch nicht signiert ist, zeigt Windows beim ersten Start „Der Computer wurde durch Windows geschützt“: **Weitere Informationen → Trotzdem ausführen**.

Daten liegen in `%LOCALAPPDATA%\Mail42`, Passwörter in der Windows-Anmeldeinformationsverwaltung.

## Selbst bauen

Voraussetzungen: Rust (stable), .NET 8 SDK, unter Windows zusätzlich die Windows App SDK-Workload (Visual Studio 2022 mit „WinUI-Anwendungsentwicklung“ oder nur das .NET SDK).

```powershell
cargo test -p mail42-core
cargo build -p mail42-core --release
dotnet run --project apps/windows/Mail42.SmokeTest -p:Mail42NativeDir=$PWD\target\release
dotnet publish apps/windows/Mail42.App/Mail42.App.csproj -c Release -r win-x64 -p:Platform=x64 --self-contained -o publish\Mail42
```

Ändert sich die Schnittstelle des Kerns, die C#-Brücke neu erzeugen: `scripts/generate-bindings.sh` (braucht `uniffi-bindgen-cs`, Version steht im Skript).

## Lizenz

Mail42 steht unter der GNU General Public License, Version 3 (siehe `LICENSE`). Jeder darf Mail42 nutzen, verändern und weitergeben, muss veränderte Fassungen aber ebenfalls unter dieser Lizenz offenlegen.
