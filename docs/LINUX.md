# Mail42 für Linux

Mail42 läuft unter Linux als eigene App (GTK 4 und libadwaita über dem gemeinsamen Rust-Kern).
Vorbild ist die Android-App: schwarzer Streifen oben, schwarze Seitenleiste, Liste und Mail nebeneinander,
Startseite mit Deep Thought, Kalender, Startbild mit der 42.

## Herunterladen

- **Mail42.flatpak** (empfohlen, läuft auf jedem Zorin OS 17 und 18, Ubuntu, Fedora …):
  https://github.com/kaiheyden/mail42/releases/download/testversion-linux/Mail42.flatpak
- **Mail42.deb** (nur Zorin OS 18 / Ubuntu 24.04 und neuer):
  https://github.com/kaiheyden/mail42/releases/download/testversion-linux/Mail42.deb

## Installieren unter Zorin OS

1. Mail42.flatpak herunterladen (landet im Ordner „Downloads“).
2. Doppelklick auf die Datei. Die App „Software“ öffnet sich.
3. Auf **Installieren** klicken. Beim ersten Mal lädt Zorin dazu die GNOME-Laufzeit (einmalig, etwa 300 MB).
4. Mail42 steht danach im Startmenü (Zorin-Menü unten links, „Mail42“ tippen).

Klappt der Doppelklick nicht, im Terminal (Strg+Alt+T):

```
flatpak install --user ~/Downloads/Mail42.flatpak
```

Eine neue Testversion wird genauso installiert; sie ersetzt die alte, Konten und Mails bleiben.

## Was wo liegt

- Mails und Einstellungen: `~/.var/app/de.klug.Mail42/data/Mail42` (Flatpak) bzw. `~/.local/share/Mail42` (.deb).
- Passwörter: im GNOME-Schlüsselbund („Passwörter und Schlüssel“), nie in der Datenbank.

## Für Entwickler

- Code: `apps/linux` (eigener Cargo-Arbeitsbereich, bindet `core` direkt ein, ohne UniFFI).
- Bauen (Ubuntu 24.04): `sudo apt install libgtk-4-dev libadwaita-1-dev libwebkitgtk-6.0-dev libdbus-1-dev`,
  dann `cargo run --manifest-path apps/linux/Cargo.toml -- --demo`.
- Startoptionen: `--demo` (eigenes Demo-Postfach), `--view intro|home|mail|reader|compose|calendar|bigthought|settings|account`,
  `--theme dark|light`.
- Automatischer Bau: `.github/workflows/linux.yml` (Bildschirmfotos aller Ansichten, .deb und Flatpak, Release
  `testversion-linux`). Flatpak-Bauanleitung: `apps/linux/packaging/de.klug.Mail42.yml` (GNOME-Laufzeit 51).
- Passwörter: `apps/linux/src/vault.rs` setzt beim Start den Schlüsselbund des Desktops in den Kern
  (`mail42_core::use_secret_vault`). Ohne Schlüsselbund-Dienst nimmt der Kern seinen Ersatzspeicher.
