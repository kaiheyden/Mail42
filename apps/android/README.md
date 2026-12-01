# Mail42 für Android (pausiert)

Stand 01.12.2026: Auf Wunsch von Kai pausiert, zuerst kommen Windows und Mac.

Geplant (mit Windows- und Mac-Thread abgestimmt):
- Kotlin + Jetpack Compose über die Kotlin-Brücke des gemeinsamen Kerns (UniFFI 0.28.3).
- Brücke erzeugen: `tools/uniffi-bindgen` bauen, dann
  `uniffi-bindgen generate --library target/debug/libmail42_core.so --language kotlin --config apps/android/uniffi.toml`.
  Braucht JNA (`net.java.dev.jna:jna:5.x@aar`).
- Kern für Android: cargo-ndk (arm64-v8a, x86_64). native-tls braucht auf Android OpenSSL:
  in core/Cargo.toml `[target.'cfg(target_os = "android")'.dependencies] openssl = { version = "0.10", features = ["vendored"] }`;
  Zertifikate über `SSL_CERT_DIR=/system/etc/security/cacerts` beim Start setzen.
- Passwörter: secrets.rs fällt auf Android auf den Ersatzspeicher in der Datenbank zurück; später Android Keystore.
- Eigener Workflow `.github/workflows/android.yml` (nur Linux, nur bei apps/android/** oder core/**), Release-Tag `testversion-android`,
  build.yml paths-ignore um die Android-Pfade ergänzen.
- Oberfläche: Intro mit Start-Knopf, Startseite mit Kacheln, Mailliste mit Wischgesten (Archivieren/Löschen),
  langes Drücken für Mehrfachauswahl, Lesen, Schreiben, Spiel „Keine Panik“ im Querformat mit Touch.
- Hier sind dl.google.com und maven.google.com gesperrt, deshalb kann im Cloud-Thread nicht lokal gebaut werden.
  GitHub-Minuten sind knapp: sparsam bauen.
