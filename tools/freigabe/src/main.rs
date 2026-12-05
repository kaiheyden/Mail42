//! Freigabe-Werkzeug für Mail42.
//!
//!   mail42-freigabe schluessel <Datei für den geheimen Schlüssel>
//!       Erzeugt einmalig das Schlüsselpaar der Firma. Der geheime Schlüssel bleibt bei der Person,
//!       die Versionen freigibt. Der öffentliche wird in die App eingebaut (MAIL42_UPDATE_KEY).
//!
//!   mail42-freigabe freigeben <geheimer Schlüssel> <kanal> <nummer> <version> <Setup.exe|Mail42.dmg> <Zielordner> [Was ist neu]
//!       Schreibt <kanal>.json, <kanal>.json.sig und die Installationsdatei in den Zielordner.
//!       Für den Mac (eine .dmg-Datei) heißen die Freigaben <kanal>-mac.json und <kanal>-mac.json.sig;
//!       Windows und Mac können so im selben Update-Ordner liegen.
//!       Dessen Inhalt kommt in den Update-Ordner auf dem Server.
//!
//! Was die Apps daraus machen, steht in core/src/update.rs und docs/UPDATES.md.

use std::path::Path;
use std::process::ExitCode;

use base64::Engine as _;
use ed25519_dalek::{Signer, SigningKey};
use sha2::{Digest, Sha256};

const B64: base64::engine::GeneralPurpose = base64::engine::general_purpose::STANDARD;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.is_empty() {
        // Doppelklick ohne Angaben: das Schlüsselpaar der Firma erzeugen, mit Erklärung.
        return first_setup();
    }
    let result = match args.first().map(String::as_str) {
        Some("schluessel") if args.len() == 2 => new_key(Path::new(&args[1])),
        Some("freigeben") if args.len() == 7 || args.len() == 8 => release(
            Path::new(&args[1]),
            &args[2],
            &args[3],
            &args[4],
            Path::new(&args[5]),
            Path::new(&args[6]),
            args.get(7).map(String::as_str).unwrap_or(""),
        ),
        _ => Err("Aufruf:\n  mail42-freigabe schluessel <Datei>\n  mail42-freigabe freigeben <Schlüsseldatei> <stabil|test> <nummer> <version> <Setup.exe|Mail42.dmg> <Zielordner> [Was ist neu]".into()),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(text) => {
            eprintln!("{text}");
            ExitCode::FAILURE
        }
    }
}

/// Der Weg für Menschen: Programm doppelt anklicken, zwei Dateien entstehen daneben.
fn first_setup() -> ExitCode {
    let folder = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(Path::to_path_buf))
        .unwrap_or_else(|| Path::new(".").to_path_buf());
    let secret = folder.join("Mail42-Update-Schluessel-GEHEIM.txt");
    let public = folder.join("Mail42-Schluessel-oeffentlich.txt");
    println!("Mail42: Schlüssel für sichere Updates");
    println!("=====================================");
    println!();
    let code = if secret.exists() {
        println!("Hier liegt schon ein Schlüssel: {}", secret.display());
        println!(
            "Es wird kein neuer erzeugt, sonst bekämen die bisherigen Apps keine Updates mehr."
        );
        ExitCode::FAILURE
    } else {
        match new_key(&secret) {
            Ok(()) => {
                let key = read_key(&secret)
                    .map(|k| B64.encode(k.verifying_key().as_bytes()))
                    .unwrap_or_default();
                let _ = std::fs::write(&public, &key);
                println!();
                println!("Fertig. Es gibt jetzt zwei Dateien neben diesem Programm:");
                println!();
                println!("1. Mail42-Update-Schluessel-GEHEIM.txt");
                println!("   Das ist der Firmenstempel für Updates. Den Inhalt im Passwort-Manager ablegen,");
                println!(
                    "   eine Kopie auf einen USB-Stick an einen sicheren Ort. Niemandem schicken."
                );
                println!("   Danach die Datei von diesem Rechner löschen.");
                println!();
                println!("2. Mail42-Schluessel-oeffentlich.txt");
                println!("   Damit prüft Mail42 den Stempel. Diese Datei ist nicht geheim und darf weitergegeben werden.");
                ExitCode::SUCCESS
            }
            Err(text) => {
                eprintln!("{text}");
                ExitCode::FAILURE
            }
        }
    };
    println!();
    println!("Zum Schließen die Eingabetaste drücken.");
    let _ = std::io::stdin().read_line(&mut String::new());
    code
}

fn new_key(file: &Path) -> Result<(), String> {
    if file.exists() {
        return Err(format!(
            "{} gibt es schon. Ein neuer Schlüssel würde alle bisherigen Apps von Updates abschneiden.",
            file.display()
        ));
    }
    let mut seed = [0u8; 32];
    getrandom::getrandom(&mut seed).map_err(|e| format!("Kein Zufall verfügbar: {e}"))?;
    let key = SigningKey::from_bytes(&seed);
    std::fs::write(file, B64.encode(seed)).map_err(|e| format!("{}: {e}", file.display()))?;
    println!("Geheimer Schlüssel gespeichert in {}", file.display());
    println!(
        "Gut verwahren und nie weitergeben. Ohne ihn lässt sich keine Version mehr freigeben."
    );
    println!();
    println!("Öffentlicher Schlüssel für die App (MAIL42_UPDATE_KEY):");
    println!("{}", B64.encode(key.verifying_key().as_bytes()));
    Ok(())
}

fn read_key(file: &Path) -> Result<SigningKey, String> {
    let text = std::fs::read_to_string(file).map_err(|e| format!("{}: {e}", file.display()))?;
    let bytes = B64
        .decode(text.trim())
        .map_err(|_| "Der geheime Schlüssel ist unlesbar.".to_string())?;
    let seed: [u8; 32] = bytes
        .try_into()
        .map_err(|_| "Der geheime Schlüssel hat die falsche Länge.".to_string())?;
    Ok(SigningKey::from_bytes(&seed))
}

fn release(
    key_file: &Path,
    channel: &str,
    serial: &str,
    version: &str,
    setup: &Path,
    out: &Path,
    notes: &str,
) -> Result<(), String> {
    if channel != "stabil" && channel != "test" {
        return Err("Der Kanal ist „stabil“ oder „test“.".into());
    }
    let serial: u64 = serial.parse().ok().filter(|n| *n > 0).ok_or(
        "Die Nummer der Freigabe ist eine Zahl größer als null und steigt mit jeder Freigabe.",
    )?;
    if version.split('.').any(|p| p.parse::<u64>().is_err()) {
        return Err("Die Version sieht so aus: 0.3.12".into());
    }
    let key = read_key(key_file)?;
    let bytes = std::fs::read(setup).map_err(|e| format!("{}: {e}", setup.display()))?;
    let digest: String = Sha256::digest(&bytes)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect();
    let mac = setup
        .extension()
        .is_some_and(|e| e.eq_ignore_ascii_case("dmg"));
    let (file, channel) = if mac {
        (format!("Mail42-{version}.dmg"), format!("{channel}-mac"))
    } else {
        (format!("Mail42-Setup-{version}.exe"), channel.to_string())
    };
    let manifest = serde_json::json!({
        "serial": serial,
        "version": version,
        "file": file,
        "sha256": digest,
        "size": bytes.len(),
        "notes": notes,
    })
    .to_string();
    let signature = B64.encode(key.sign(manifest.as_bytes()).to_bytes());

    std::fs::create_dir_all(out).map_err(|e| format!("{}: {e}", out.display()))?;
    let write = |name: &str, content: &[u8]| {
        std::fs::write(out.join(name), content).map_err(|e| format!("{name}: {e}"))
    };
    write(&file, &bytes)?;
    write(&format!("{channel}.json"), manifest.as_bytes())?;
    write(&format!("{channel}.json.sig"), signature.as_bytes())?;
    let system = if mac { "Mac" } else { "Windows" };
    println!("Freigabe {serial}: Version {version} für {system} im Kanal „{channel}“.");
    println!("Diese drei Dateien in den Update-Ordner auf dem Server legen (die Installationsdatei zuerst):");
    println!("  {file}\n  {channel}.json\n  {channel}.json.sig");
    Ok(())
}
