//! Sichere Updates vom eigenen Server.
//!
//! Auf dem Server liegen pro Kanal („stabil“ für alle, „test“ für den Testrechner) zwei kleine Dateien:
//! die Beschreibung der freigegebenen Version und ihre Unterschrift. Daneben liegt die Installationsdatei.
//! Mail42 spielt nur ein, was mit dem Schlüssel der Firma unterschrieben ist und dessen Inhalt Byte für Byte
//! zur unterschriebenen Prüfsumme passt. Wer den Server kapert, kann den Apps deshalb nichts unterschieben.
//!
//! Jede Freigabe trägt eine laufende Nummer. Mail42 nimmt nie eine ältere Freigabe an als die zuletzt gesehene.
//! So kann niemand eine alte, fehlerhafte Version wieder einspielen. Zurückrollen geht trotzdem:
//! als neue Freigabe mit höherer Nummer, die auf die ältere Version zeigt.

use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use base64::Engine as _;
use ed25519_dalek::{Signature, Verifier, VerifyingKey};
use sha2::{Digest, Sha256};

use crate::error::{Mail42Error, Result};

/// Installationsdateien sind etwa 70 MB groß. Alles weit darüber ist ein Fehler oder ein Angriff.
const MAX_SETUP_BYTES: u64 = 600 * 1024 * 1024;
const MAX_MANIFEST_BYTES: u64 = 64 * 1024;

/// Für welches Betriebssystem eine Freigabe gilt. Windows und Mac liegen im selben Ordner,
/// aber in getrennten Freigaben: `stabil.json` (Windows, Setup.exe) und `stabil-mac.json` (Mac, .dmg).
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct Platform {
    /// Wird an den Kanalnamen gehängt.
    pub suffix: &'static str,
    /// Endung der Installationsdatei.
    pub extension: &'static str,
}

#[cfg_attr(target_os = "linux", allow(dead_code))]
pub(crate) const WINDOWS: Platform = Platform {
    suffix: "",
    extension: ".exe",
};
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub(crate) const MAC: Platform = Platform {
    suffix: "-mac",
    extension: ".dmg",
};

#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
pub(crate) const LINUX: Platform = Platform {
    suffix: "-linux",
    extension: ".flatpak",
};

/// Die Plattform, auf der Mail42 gerade läuft.
#[cfg(target_os = "macos")]
pub(crate) const HERE: Platform = MAC;
#[cfg(target_os = "linux")]
pub(crate) const HERE: Platform = LINUX;
#[cfg(not(any(target_os = "macos", target_os = "linux")))]
pub(crate) const HERE: Platform = WINDOWS;

/// Eine freigegebene Version, so wie sie unterschrieben auf dem Server liegt.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Release {
    /// Laufende Nummer der Freigabe, steigt mit jeder Freigabe.
    pub serial: u64,
    pub version: String,
    /// Name der Installationsdatei im selben Ordner.
    pub file: String,
    pub sha256: String,
    pub size: u64,
    /// Was neu ist, für die Anzeige.
    pub notes: String,
}

fn bad(text: &str) -> Mail42Error {
    Mail42Error::InvalidInput(format!("Update abgelehnt: {text}"))
}

/// Der öffentliche Schlüssel der Firma, beim Bauen der App fest eingebaut. Ohne ihn gibt es keine Updates.
pub(crate) fn built_in_key() -> Option<&'static str> {
    option_env!("MAIL42_UPDATE_KEY").filter(|k| !k.trim().is_empty())
}

fn decode_key(public_key: &str) -> Result<VerifyingKey> {
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(public_key.trim())
        .map_err(|_| bad("Der eingebaute Schlüssel ist unlesbar."))?;
    let bytes: [u8; 32] = bytes
        .try_into()
        .map_err(|_| bad("Der eingebaute Schlüssel hat die falsche Länge."))?;
    VerifyingKey::from_bytes(&bytes).map_err(|_| bad("Der eingebaute Schlüssel ist ungültig."))
}

/// Prüft die Unterschrift und liest erst danach, was in der Freigabe steht.
pub(crate) fn verify_release_for(
    platform: Platform,
    manifest: &[u8],
    signature: &str,
    public_key: &str,
) -> Result<Release> {
    let key = decode_key(public_key)?;
    let signature = base64::engine::general_purpose::STANDARD
        .decode(signature.trim())
        .ok()
        .and_then(|b| Signature::from_slice(&b).ok())
        .ok_or_else(|| bad("Die Unterschrift ist unlesbar."))?;
    key.verify(manifest, &signature)
        .map_err(|_| bad("Die Unterschrift passt nicht. Die Freigabe stammt nicht von eurer Firma oder wurde verändert."))?;

    let json: serde_json::Value =
        serde_json::from_slice(manifest).map_err(|_| bad("Die Freigabe ist unlesbar."))?;
    let text = |name: &str| {
        json.get(name)
            .and_then(|v| v.as_str())
            .map(|s| s.trim().to_string())
            .unwrap_or_default()
    };
    let number = |name: &str| json.get(name).and_then(|v| v.as_u64()).unwrap_or(0);
    let release = Release {
        serial: number("serial"),
        version: text("version"),
        file: text("file"),
        sha256: text("sha256").to_lowercase(),
        size: number("size"),
        notes: text("notes"),
    };
    if release.serial == 0 || parse_version(&release.version).is_none() {
        return Err(bad("Nummer oder Version der Freigabe fehlen."));
    }
    // Nur ein schlichter Dateiname: kein Pfad, keine andere Adresse.
    let plain_name = !release.file.is_empty()
        && release.file.len() <= 120
        && release.file.to_lowercase().ends_with(platform.extension)
        && !release.file.starts_with('.')
        && release
            .file
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'));
    if !plain_name {
        return Err(bad("Der Name der Installationsdatei ist nicht zulässig."));
    }
    if release.sha256.len() != 64 || !release.sha256.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err(bad("Die Prüfsumme fehlt."));
    }
    if release.size == 0 || release.size > MAX_SETUP_BYTES {
        return Err(bad("Die Größe der Installationsdatei ist nicht plausibel."));
    }
    Ok(release)
}

/// „0.3.12“ → [0, 3, 12]
pub(crate) fn parse_version(version: &str) -> Option<Vec<u64>> {
    let parts: Option<Vec<u64>> = version.trim().split('.').map(|p| p.parse().ok()).collect();
    parts.filter(|p| !p.is_empty() && p.len() <= 4)
}

fn same_version(a: &str, b: &str) -> bool {
    let norm = |v: &str| {
        let mut parts = parse_version(v).unwrap_or_default();
        while parts.len() > 1 && parts.last() == Some(&0) {
            parts.pop();
        }
        parts
    };
    norm(a) == norm(b)
}

fn check_address(base_url: &str) -> Result<String> {
    let base = base_url.trim().trim_end_matches('/').to_string();
    let local = base.starts_with("http://127.0.0.1:") || base.starts_with("http://localhost:");
    if base.starts_with("https://") || local {
        Ok(base)
    } else {
        Err(Mail42Error::InvalidInput(
            "Die Adresse des Update-Servers muss mit https:// beginnen.".into(),
        ))
    }
}

pub(crate) fn channel_name(channel: &str) -> &'static str {
    if channel.trim().eq_ignore_ascii_case("test") {
        "test"
    } else {
        "stabil"
    }
}

fn agent() -> Result<ureq::Agent> {
    let tls = native_tls::TlsConnector::new()
        .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
    Ok(ureq::AgentBuilder::new()
        .user_agent(crate::USER_AGENT)
        .tls_connector(Arc::new(tls))
        .timeout_connect(Duration::from_secs(15))
        .timeout_read(Duration::from_secs(60))
        .redirects(0)
        .build())
}

fn unreachable(e: impl std::fmt::Display) -> Mail42Error {
    Mail42Error::Connection(format!("Der Update-Server ist nicht erreichbar ({e})"))
}

fn fetch_small(url: &str) -> Result<Vec<u8>> {
    let response = agent()?.get(url).call().map_err(unreachable)?;
    let mut bytes = vec![];
    response
        .into_reader()
        .take(MAX_MANIFEST_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(unreachable)?;
    if bytes.len() as u64 > MAX_MANIFEST_BYTES {
        return Err(bad("Die Freigabe ist ungewöhnlich groß."));
    }
    Ok(bytes)
}

/// Was die Prüfung ergeben hat.
#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Found {
    /// Die laufende Version ist die freigegebene.
    UpToDate(Release),
    /// Es ist eine andere Version freigegeben (neuer oder, beim Zurückrollen, älter).
    Install(Release),
}

/// Holt die aktuelle Freigabe des Kanals und prüft sie. `last_serial` ist die höchste bisher gesehene Nummer.
pub(crate) fn check(
    base_url: &str,
    channel: &str,
    current_version: &str,
    public_key: &str,
    last_serial: u64,
) -> Result<Found> {
    check_for(
        HERE,
        base_url,
        channel,
        current_version,
        public_key,
        last_serial,
    )
}

pub(crate) fn check_for(
    platform: Platform,
    base_url: &str,
    channel: &str,
    current_version: &str,
    public_key: &str,
    last_serial: u64,
) -> Result<Found> {
    let base = check_address(base_url)?;
    let name = format!("{}{}", channel_name(channel), platform.suffix);
    let manifest = fetch_small(&format!("{base}/{name}.json"))?;
    let signature = fetch_small(&format!("{base}/{name}.json.sig"))?;
    let release = verify_release_for(
        platform,
        &manifest,
        &String::from_utf8_lossy(&signature),
        public_key,
    )?;
    if release.serial < last_serial {
        return Err(bad(
            "Der Server bietet eine ältere Freigabe an als die zuletzt gesehene.",
        ));
    }
    Ok(if same_version(&release.version, current_version) {
        Found::UpToDate(release)
    } else {
        Found::Install(release)
    })
}

/// Lädt die Installationsdatei und gibt sie nur heraus, wenn Größe und Prüfsumme zur Freigabe passen.
pub(crate) fn download(base_url: &str, release: &Release, target_dir: &Path) -> Result<PathBuf> {
    let base = check_address(base_url)?;
    std::fs::create_dir_all(target_dir)
        .map_err(|e| Mail42Error::Storage(format!("{}: {e}", target_dir.display())))?;
    let target = target_dir.join(&release.file);
    let partial = target_dir.join(format!("{}.teil", release.file));
    let store = |e: std::io::Error| Mail42Error::Storage(format!("Update speichern: {e}"));

    let response = agent()?
        .get(&format!("{base}/{}", release.file))
        .call()
        .map_err(unreachable)?;
    let mut reader = response.into_reader().take(release.size + 1);
    let mut file = std::fs::File::create(&partial).map_err(store)?;
    let mut hash = Sha256::new();
    let mut total = 0u64;
    let mut buf = vec![0u8; 256 * 1024];
    loop {
        let n = reader.read(&mut buf).map_err(unreachable)?;
        if n == 0 {
            break;
        }
        total += n as u64;
        hash.update(&buf[..n]);
        file.write_all(&buf[..n]).map_err(store)?;
    }
    file.flush().map_err(store)?;
    drop(file);
    let digest: String = hash.finalize().iter().map(|b| format!("{b:02x}")).collect();
    if total != release.size || digest != release.sha256 {
        let _ = std::fs::remove_file(&partial);
        return Err(bad(
            "Die geladene Installationsdatei passt nicht zur unterschriebenen Freigabe.",
        ));
    }
    let _ = std::fs::remove_file(&target);
    std::fs::rename(&partial, &target).map_err(store)?;
    Ok(target)
}

/// Hilfen für Tests: Schlüssel, Unterschrift, Freigabe und ein nachgebauter Update-Server.
#[cfg(test)]
pub(crate) mod testing {
    use super::*;
    use ed25519_dalek::Signer;
    pub(crate) use ed25519_dalek::SigningKey;
    use std::collections::HashMap;
    use std::io::{BufRead, BufReader};
    use std::net::TcpListener;

    pub(crate) fn keys(seed: u8) -> (SigningKey, String) {
        let signing = SigningKey::from_bytes(&[seed; 32]);
        let public =
            base64::engine::general_purpose::STANDARD.encode(signing.verifying_key().as_bytes());
        (signing, public)
    }

    pub(crate) fn sign(key: &SigningKey, manifest: &[u8]) -> String {
        base64::engine::general_purpose::STANDARD.encode(key.sign(manifest).to_bytes())
    }

    pub(crate) fn manifest(serial: u64, version: &str, setup: &[u8]) -> Vec<u8> {
        manifest_for(WINDOWS, serial, version, setup)
    }

    /// So heißt die Installationsdatei, wie das Freigabe-Werkzeug sie ablegt.
    pub(crate) fn installer_name(platform: Platform, version: &str) -> String {
        if platform == MAC {
            format!("Mail42-{version}.dmg")
        } else if platform == LINUX {
            format!("Mail42-{version}.flatpak")
        } else {
            format!("Mail42-Setup-{version}.exe")
        }
    }

    pub(crate) fn manifest_for(
        platform: Platform,
        serial: u64,
        version: &str,
        setup: &[u8],
    ) -> Vec<u8> {
        let digest: String = Sha256::digest(setup)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        serde_json::json!({
            "serial": serial, "version": version, "file": installer_name(platform, version),
            "sha256": digest, "size": setup.len(), "notes": "Drucken und Entwürfe"
        })
        .to_string()
        .into_bytes()
    }

    /// Ein nachgebauter Update-Server, der feste Dateien ausliefert.
    pub(crate) fn server(files: HashMap<String, Vec<u8>>) -> String {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let base = format!(
            "http://127.0.0.1:{}/updates",
            listener.local_addr().unwrap().port()
        );
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let Ok(stream) = stream else { return };
                let mut reader = BufReader::new(stream);
                let mut first = String::new();
                let _ = reader.read_line(&mut first);
                loop {
                    let mut line = String::new();
                    if reader.read_line(&mut line).unwrap_or(0) == 0 || line == "\r\n" {
                        break;
                    }
                }
                let path = first.split_whitespace().nth(1).unwrap_or("").to_string();
                let mut stream = reader.into_inner();
                let answer = match files.get(path.trim_start_matches("/updates/")) {
                    Some(body) => {
                        let mut a = format!(
                            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                            body.len()
                        )
                        .into_bytes();
                        a.extend_from_slice(body);
                        a
                    }
                    None => {
                        b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                            .to_vec()
                    }
                };
                let _ = stream.write_all(&answer);
            }
        });
        base
    }
}

#[cfg(test)]
mod tests {
    use super::testing::*;
    use super::*;
    use std::collections::HashMap;

    #[test]
    fn only_signed_releases_are_accepted() {
        let (key, public) = keys(7);
        let (stranger, _) = keys(9);
        let m = manifest(5, "0.3.0", b"setup");
        let release = verify_release_for(WINDOWS, &m, &sign(&key, &m), &public).unwrap();
        assert_eq!((release.serial, release.version.as_str()), (5, "0.3.0"));
        assert_eq!(release.file, "Mail42-Setup-0.3.0.exe");

        // Fremde Unterschrift, veränderter Inhalt, kaputte Unterschrift.
        assert!(
            verify_release_for(WINDOWS, &m, &sign(&stranger, &m), &public)
                .unwrap_err()
                .to_string()
                .contains("Unterschrift passt nicht")
        );
        let mut changed = m.clone();
        let at = changed.iter().position(|b| *b == b'5').unwrap();
        changed[at] = b'6';
        assert!(verify_release_for(WINDOWS, &changed, &sign(&key, &m), &public).is_err());
        assert!(verify_release_for(WINDOWS, &m, "kein base64 !!", &public).is_err());
        assert!(verify_release_for(WINDOWS, &m, &sign(&key, &m), "zu kurz").is_err());

        // Auch richtig unterschrieben gilt: kein Pfad, keine fremde Adresse als Dateiname.
        for file in [
            "../boese.exe",
            "https://fremd.example/x.exe",
            "setup.msi",
            ".exe",
            "a b.exe",
        ] {
            let m = serde_json::json!({"serial": 1, "version": "1.0", "file": file, "sha256": "a".repeat(64), "size": 5})
                .to_string()
                .into_bytes();
            assert!(
                verify_release_for(WINDOWS, &m, &sign(&key, &m), &public).is_err(),
                "{file}"
            );
        }
    }

    #[test]
    fn versions_compare_by_number() {
        assert!(same_version("0.3", "0.3.0"));
        assert!(!same_version("0.3.10", "0.3.1"));
        assert_eq!(parse_version("0.3.12"), Some(vec![0, 3, 12]));
        assert_eq!(parse_version("neu"), None);
        assert_eq!(channel_name("Test"), "test");
        assert_eq!(channel_name(""), "stabil");
        assert!(check_address("http://fremd.example/updates").is_err());
        assert!(check_address("https://mail.firma.example/updates/").is_ok());
    }

    #[test]
    fn update_is_found_downloaded_and_checked() {
        let (key, public) = keys(7);
        let setup = b"Das ist die Installationsdatei.".repeat(5000);
        let stable = manifest(12, "0.3.0", &setup);
        let test = manifest(13, "0.4.0", &setup);
        let mut files = HashMap::new();
        files.insert(
            "stabil.json.sig".to_string(),
            sign(&key, &stable).into_bytes(),
        );
        files.insert("stabil.json".to_string(), stable);
        files.insert("test.json.sig".to_string(), sign(&key, &test).into_bytes());
        files.insert("test.json".to_string(), test);
        files.insert("Mail42-Setup-0.3.0.exe".to_string(), setup.clone());
        // Auf dem Server liegt unter dem Namen der Testversion etwas anderes als unterschrieben.
        files.insert(
            "Mail42-Setup-0.4.0.exe".to_string(),
            b"untergeschoben".to_vec(),
        );
        let base = server(files);

        assert!(matches!(
            check_for(WINDOWS, &base, "stabil", "0.3.0", &public, 12).unwrap(),
            Found::UpToDate(_)
        ));
        let Found::Install(release) =
            check_for(WINDOWS, &base, "stabil", "0.2.9", &public, 3).unwrap()
        else {
            panic!("Update erwartet")
        };
        // Zurückrollen: läuft schon eine neuere Version, wird die freigegebene ältere angeboten.
        assert!(matches!(
            check_for(WINDOWS, &base, "stabil", "0.5.0", &public, 12).unwrap(),
            Found::Install(_)
        ));
        // Eine ältere Freigabe als die zuletzt gesehene wird nicht angenommen.
        assert!(check_for(WINDOWS, &base, "stabil", "0.2.9", &public, 40)
            .unwrap_err()
            .to_string()
            .contains("ältere Freigabe"));
        // Falscher Schlüssel in der App: nichts geht.
        assert!(check_for(WINDOWS, &base, "stabil", "0.2.9", &keys(9).1, 0).is_err());

        let dir = tempfile::tempdir().unwrap();
        let path = download(&base, &release, dir.path()).unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), setup);

        let Found::Install(swapped) =
            check_for(WINDOWS, &base, "test", "0.3.0", &public, 12).unwrap()
        else {
            panic!("Update erwartet")
        };
        let error = download(&base, &swapped, dir.path())
            .unwrap_err()
            .to_string();
        assert!(
            error.contains("passt nicht zur unterschriebenen Freigabe"),
            "{error}"
        );
        assert!(!dir.path().join("Mail42-Setup-0.4.0.exe").exists());
        assert!(!dir.path().join("Mail42-Setup-0.4.0.exe.teil").exists());

        let nowhere = check_for(
            WINDOWS,
            "http://127.0.0.1:9/updates",
            "stabil",
            "0.1",
            &public,
            0,
        )
        .unwrap_err();
        assert!(
            nowhere.to_string().contains("nicht erreichbar"),
            "{nowhere}"
        );
    }

    #[test]
    fn mac_and_windows_have_separate_releases() {
        let (key, public) = keys(7);
        let dmg = b"Das ist das Mac-Abbild.".repeat(3000);
        let digest: String = Sha256::digest(&dmg)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        let mac = serde_json::json!({
            "serial": 4, "version": "0.5.0", "file": "Mail42-0.5.0.dmg",
            "sha256": digest, "size": dmg.len(), "notes": ""
        })
        .to_string()
        .into_bytes();
        let windows = manifest(4, "0.6.0", b"setup");
        // Eine Windows-Datei gilt auf dem Mac nicht und umgekehrt.
        assert!(verify_release_for(MAC, &windows, &sign(&key, &windows), &public).is_err());
        assert!(verify_release_for(WINDOWS, &mac, &sign(&key, &mac), &public).is_err());

        let mut files = HashMap::new();
        files.insert(
            "stabil-mac.json.sig".to_string(),
            sign(&key, &mac).into_bytes(),
        );
        files.insert("stabil-mac.json".to_string(), mac);
        files.insert(
            "stabil.json.sig".to_string(),
            sign(&key, &windows).into_bytes(),
        );
        files.insert("stabil.json".to_string(), windows);
        files.insert("Mail42-0.5.0.dmg".to_string(), dmg.clone());
        let base = server(files);

        let Found::Install(release) = check_for(MAC, &base, "stabil", "0.4.0", &public, 0).unwrap()
        else {
            panic!("Update erwartet")
        };
        assert_eq!(release.version, "0.5.0");
        let Found::Install(win) = check_for(WINDOWS, &base, "stabil", "0.4.0", &public, 0).unwrap()
        else {
            panic!("Update erwartet")
        };
        assert_eq!(win.version, "0.6.0");
        let dir = tempfile::tempdir().unwrap();
        let path = download(&base, &release, dir.path()).unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), dmg);
    }
}
