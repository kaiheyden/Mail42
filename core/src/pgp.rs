//! OpenPGP: Schlüssel erzeugen und lesen, Mails verschlüsseln, entschlüsseln, unterschreiben und
//! Unterschriften prüfen.
//!
//! Dieses Modul kennt keine Konten und keine Datenbank. Es arbeitet nur mit Schlüsseln und Texten
//! in der üblichen Textform („-----BEGIN PGP …“), damit es sich gut prüfen lässt. Schlüssel
//! entstehen im Format, das auch GnuPG, Thunderbird und Outlook-Erweiterungen verstehen
//! (Ed25519 zum Unterschreiben, Curve25519 zum Verschlüsseln).

use pgp::composed::{
    ArmorOptions, Deserializable, EncryptionCaps, KeyType, Message, MessageBuilder,
    SecretKeyParamsBuilder, SignedPublicKey, SignedSecretKey, SubkeyParamsBuilder,
};
use pgp::crypto::ecc_curve::ECCCurve;
use pgp::crypto::hash::HashAlgorithm;
use pgp::crypto::sym::SymmetricKeyAlgorithm;
use pgp::types::{CompressionAlgorithm, KeyDetails, Password};
use rand::thread_rng;

use crate::error::{Mail42Error, Result};

/// Ein frisch erzeugtes Schlüsselpaar.
pub(crate) struct NewKey {
    /// Geheimer Schlüssel. Gehört in den Schlüsselbund des Betriebssystems, nie in die Datenbank.
    pub secret: String,
    /// Öffentlicher Schlüssel zum Weitergeben.
    pub public: String,
    pub fingerprint: String,
}

/// Was in einem öffentlichen Schlüssel steht.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct PublicInfo {
    pub fingerprint: String,
    /// Einträge wie „Anna Schmidt <anna@example.com>“.
    pub user_ids: Vec<String>,
    /// Mailadressen aus den Einträgen, klein geschrieben.
    pub emails: Vec<String>,
    /// Der Schlüssel sauber neu geschrieben.
    pub armored: String,
}

/// Ergebnis des Entschlüsselns.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Opened {
    pub data: Vec<u8>,
    /// War die Nachricht unterschrieben?
    pub signed: bool,
    /// Fingerabdruck des bekannten Schlüssels, dessen Unterschrift stimmt.
    pub signed_by: Option<String>,
}

fn broken(what: &str, e: impl std::fmt::Display) -> Mail42Error {
    Mail42Error::InvalidInput(format!("{what} ({e})"))
}

fn fingerprint(key: &impl KeyDetails) -> String {
    key.fingerprint().to_string().to_uppercase()
}

/// Erzeugt ein Schlüsselpaar für „Name <adresse>“.
pub(crate) fn generate(name: &str, email: &str) -> Result<NewKey> {
    let email = email.trim();
    if !email.contains('@') || email.contains(['<', '>', '\n', '\r']) {
        return Err(Mail42Error::InvalidInput(
            "Für den Schlüssel fehlt eine gültige Mailadresse.".into(),
        ));
    }
    let name = name.trim().replace(['<', '>', '\n', '\r'], "");
    let uid = if name.is_empty() {
        format!("<{email}>")
    } else {
        format!("{name} <{email}>")
    };
    let mut encrypt = SubkeyParamsBuilder::default();
    encrypt
        .key_type(KeyType::ECDH(ECCCurve::Curve25519Legacy))
        .can_sign(false)
        .can_encrypt(EncryptionCaps::All)
        .can_authenticate(false);
    let mut params = SecretKeyParamsBuilder::default();
    params
        .key_type(KeyType::Ed25519Legacy)
        .can_certify(true)
        .can_sign(true)
        .can_encrypt(EncryptionCaps::None)
        // Ohne diese Vorlieben unterschreiben andere Programme mit dem veralteten SHA-1.
        .preferred_symmetric_algorithms(
            [SymmetricKeyAlgorithm::AES256, SymmetricKeyAlgorithm::AES128]
                .into_iter()
                .collect(),
        )
        .preferred_hash_algorithms(
            [HashAlgorithm::Sha256, HashAlgorithm::Sha512]
                .into_iter()
                .collect(),
        )
        .preferred_compression_algorithms(
            [CompressionAlgorithm::ZLIB, CompressionAlgorithm::ZIP]
                .into_iter()
                .collect(),
        )
        .primary_user_id(uid)
        .subkeys(vec![encrypt
            .build()
            .map_err(|e| broken("Schlüssel lässt sich nicht anlegen", e))?]);
    let secret = params
        .build()
        .map_err(|e| broken("Schlüssel lässt sich nicht anlegen", e))?
        .generate(thread_rng())
        .map_err(|e| broken("Schlüssel lässt sich nicht erzeugen", e))?;
    let public = SignedPublicKey::from(secret.clone());
    Ok(NewKey {
        fingerprint: fingerprint(&public),
        secret: secret
            .to_armored_string(ArmorOptions::default())
            .map_err(|e| broken("Schlüssel lässt sich nicht schreiben", e))?,
        public: public
            .to_armored_string(ArmorOptions::default())
            .map_err(|e| broken("Schlüssel lässt sich nicht schreiben", e))?,
    })
}

fn public_key(armored: &str) -> Result<SignedPublicKey> {
    let (key, _) = SignedPublicKey::from_string(armored.trim())
        .map_err(|e| broken("Das ist kein öffentlicher OpenPGP-Schlüssel", e))?;
    key.verify_bindings()
        .map_err(|e| broken("Der Schlüssel ist beschädigt", e))?;
    Ok(key)
}

fn secret_key(armored: &str) -> Result<SignedSecretKey> {
    let (key, _) = SignedSecretKey::from_string(armored.trim())
        .map_err(|e| broken("Das ist kein geheimer OpenPGP-Schlüssel", e))?;
    key.verify_bindings()
        .map_err(|e| broken("Der Schlüssel ist beschädigt", e))?;
    Ok(key)
}

/// Mailadresse aus „Name <adresse>“ oder einer nackten Adresse.
fn email_of(user_id: &str) -> Option<String> {
    let inner = match (user_id.rfind('<'), user_id.rfind('>')) {
        (Some(a), Some(b)) if a < b => &user_id[a + 1..b],
        _ => user_id,
    };
    let inner = inner.trim().to_lowercase();
    (inner.contains('@') && !inner.contains(' ')).then_some(inner)
}

/// Liest einen öffentlichen Schlüssel und prüft, ob er in sich stimmt.
pub(crate) fn read_public(armored: &str) -> Result<PublicInfo> {
    let key = public_key(armored)?;
    let user_ids: Vec<String> = key
        .details
        .users
        .iter()
        .map(|u| String::from_utf8_lossy(u.id.id()).trim().to_string())
        .filter(|u| !u.is_empty())
        .collect();
    let mut emails: Vec<String> = vec![];
    for e in user_ids.iter().filter_map(|u| email_of(u)) {
        if !emails.contains(&e) {
            emails.push(e);
        }
    }
    Ok(PublicInfo {
        fingerprint: fingerprint(&key),
        user_ids,
        emails,
        armored: key
            .to_armored_string(ArmorOptions::default())
            .map_err(|e| broken("Schlüssel lässt sich nicht schreiben", e))?,
    })
}

/// Der öffentliche Teil eines geheimen Schlüssels (zum Beispiel nach dem Einlesen einer Sicherung).
pub(crate) fn public_of_secret(armored: &str) -> Result<PublicInfo> {
    let public = SignedPublicKey::from(secret_key(armored)?);
    read_public(
        &public
            .to_armored_string(ArmorOptions::default())
            .map_err(|e| broken("Schlüssel lässt sich nicht schreiben", e))?,
    )
}

/// Verschlüsselt `data` für alle Empfänger und unterschreibt, wenn ein eigener Schlüssel dabei ist.
/// Ohne Empfänger wird nur unterschrieben.
pub(crate) fn seal(recipients: &[String], signer: Option<&str>, data: &[u8]) -> Result<String> {
    if recipients.is_empty() && signer.is_none() {
        return Err(Mail42Error::InvalidInput(
            "Zum Verschlüsseln fehlt der Schlüssel des Empfängers.".into(),
        ));
    }
    let keys = recipients
        .iter()
        .map(|r| public_key(r))
        .collect::<Result<Vec<_>>>()?;
    let signer = signer.map(secret_key).transpose()?;
    let failed = |e: pgp::errors::Error| broken("Verschlüsseln hat nicht geklappt", e);
    if keys.is_empty() {
        let mut builder = MessageBuilder::from_bytes("", data.to_vec());
        if let Some(s) = &signer {
            builder.sign(&s.primary_key, Password::empty(), HashAlgorithm::Sha256);
        }
        return builder
            .to_armored_string(thread_rng(), ArmorOptions::default())
            .map_err(failed);
    }
    let mut builder = MessageBuilder::from_bytes("", data.to_vec())
        .seipd_v1(thread_rng(), SymmetricKeyAlgorithm::AES256);
    for key in &keys {
        let mut found = false;
        for sub in key
            .public_subkeys
            .iter()
            .filter(|s| s.algorithm().can_encrypt())
        {
            builder.encrypt_to_key(thread_rng(), sub).map_err(failed)?;
            found = true;
        }
        if !found {
            if !key.algorithm().can_encrypt() {
                return Err(Mail42Error::InvalidInput(format!(
                    "Mit dem Schlüssel {} lässt sich nicht verschlüsseln.",
                    fingerprint(key)
                )));
            }
            builder
                .encrypt_to_key(thread_rng(), &key.primary_key)
                .map_err(failed)?;
        }
    }
    if let Some(s) = &signer {
        builder.sign(&s.primary_key, Password::empty(), HashAlgorithm::Sha256);
    }
    builder
        .to_armored_string(thread_rng(), ArmorOptions::default())
        .map_err(failed)
}

/// Öffnet eine verschlüsselte oder nur unterschriebene Nachricht. `known` sind öffentliche
/// Schlüssel, gegen die eine Unterschrift geprüft wird.
pub(crate) fn open(secret: Option<&str>, known: &[String], armored: &str) -> Result<Opened> {
    let failed = |e: pgp::errors::Error| {
        Mail42Error::InvalidInput(format!(
            "Die Nachricht lässt sich nicht entschlüsseln. Passt der Schlüssel? ({e})"
        ))
    };
    let (mut message, _) = Message::from_string(armored.trim())
        .map_err(|e| broken("Das ist keine OpenPGP-Nachricht", e))?;
    if message.is_encrypted() {
        let secret = secret.ok_or_else(|| {
            Mail42Error::InvalidInput(
                "Für diese Mail ist kein eigener Schlüssel eingerichtet.".into(),
            )
        })?;
        message = message
            .decrypt(&Password::empty(), &secret_key(secret)?)
            .map_err(failed)?;
    }
    if message.is_compressed() {
        message = message.decompress().map_err(failed)?;
    }
    let data = message
        .as_data_vec()
        .map_err(|e| broken("Die Nachricht ist beschädigt", e))?;
    let signed = message.is_signed() || message.is_one_pass_signed();
    let mut signed_by = None;
    if signed {
        for armored_key in known {
            let Ok(key) = public_key(armored_key) else {
                continue;
            };
            let ok = message.verify(&key.primary_key).is_ok()
                || key
                    .public_subkeys
                    .iter()
                    .any(|sub| message.verify(sub).is_ok());
            if ok {
                signed_by = Some(fingerprint(&key));
                break;
            }
        }
    }
    Ok(Opened {
        data,
        signed,
        signed_by,
    })
}

/// Was Mail42 über den Schutz einer Mail weiß.
#[derive(Debug, Clone, Default, PartialEq)]
pub(crate) struct Protection {
    pub encrypted: bool,
    pub signed: bool,
    /// Fingerabdruck des Schlüssels, dessen Unterschrift stimmt.
    pub signed_by: Option<String>,
    /// Warum die Mail nicht geöffnet werden konnte. Leer, wenn alles geklappt hat.
    pub problem: String,
}

const ARMOR_BEGIN: &str = "-----BEGIN PGP MESSAGE-----";
const ARMOR_END: &str = "-----END PGP MESSAGE-----";

fn armor_in(text: &str) -> Option<&str> {
    let a = text.find(ARMOR_BEGIN)?;
    let b = text[a..].find(ARMOR_END)? + a + ARMOR_END.len();
    Some(&text[a..b])
}

/// Kopfzeilen und Rest einer Mail trennen. Der Rest beginnt nach der Leerzeile.
fn split_head(raw: &[u8]) -> (&[u8], &[u8]) {
    let crlf = raw
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .map(|i| (i + 2, i + 4));
    let lf = raw
        .windows(2)
        .position(|w| w == b"\n\n")
        .map(|i| (i + 1, i + 2));
    let cut = match (crlf, lf) {
        (Some(a), Some(b)) => Some(if a.0 < b.0 { a } else { b }),
        (a, b) => a.or(b),
    };
    match cut {
        Some((head, body)) => (&raw[..head], &raw[body..]),
        None => (raw, &[]),
    }
}

/// Kopfzeilen ohne die genannten (klein geschrieben, mit Doppelpunkt), samt Fortsetzungszeilen.
fn head_without(head: &[u8], drop: &dyn Fn(&str) -> bool) -> Vec<u8> {
    let mut out = Vec::with_capacity(head.len());
    let mut skipping = false;
    for line in head.split_inclusive(|b| *b == b'\n') {
        let continued = line.first().is_some_and(|b| *b == b' ' || *b == b'\t');
        if !continued {
            let name = String::from_utf8_lossy(line.split(|b| *b == b':').next().unwrap_or(&[]))
                .trim()
                .to_lowercase();
            skipping = drop(&name);
        }
        if !skipping {
            out.extend_from_slice(line);
        }
    }
    if !out.ends_with(b"\n") && !out.is_empty() {
        out.extend_from_slice(b"\r\n");
    }
    out
}

/// Öffnet eine verschlüsselte Mail (PGP/MIME oder PGP-Text im Mailtext) und baut daraus eine
/// normale Mail mit den ursprünglichen Kopfzeilen. `None`, wenn die Mail nicht verschlüsselt ist.
/// Klappt das Öffnen nicht, kommt die Mail unverändert zurück und `problem` sagt, warum.
pub(crate) fn unwrap_mail(
    raw: &[u8],
    secret: Option<&str>,
    known: &[String],
) -> Option<(Vec<u8>, Protection)> {
    let message = crate::mime::parse(raw)?;
    let is_pgp_mime = mail_parser::MimeHeaders::is_content_type(&message, "multipart", "encrypted");
    let armored: String = if is_pgp_mime {
        message
            .parts
            .iter()
            .find_map(|p| armor_in(&String::from_utf8_lossy(p.contents())).map(str::to_string))?
    } else {
        armor_in(&message.body_text(0)?)?.to_string()
    };
    let opened = match open(secret, known, &armored) {
        Ok(o) => o,
        Err(e) => {
            let problem = match e {
                Mail42Error::InvalidInput(text) => text,
                other => other.to_string(),
            };
            return Some((
                raw.to_vec(),
                Protection {
                    encrypted: true,
                    problem,
                    ..Protection::default()
                },
            ));
        }
    };
    let (head, _) = split_head(raw);
    let mut out;
    if is_pgp_mime {
        // Der Inhalt ist selbst ein Mailteil mit eigenen Kopfzeilen. Manche Programme legen den
        // echten Betreff nur dort hinein.
        let (inner_head, _) = split_head(&opened.data);
        let inner_head = String::from_utf8_lossy(inner_head).to_lowercase();
        let inner_subject = inner_head.starts_with("subject:") || inner_head.contains("\nsubject:");
        out = head_without(head, &|name| {
            name.starts_with("content-")
                || name == "mime-version"
                || (inner_subject && name == "subject")
        });
        out.extend_from_slice(b"MIME-Version: 1.0\r\n");
        out.extend_from_slice(&opened.data);
    } else {
        out = head_without(head, &|name| {
            name.starts_with("content-") || name == "mime-version"
        });
        out.extend_from_slice(
            b"MIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: 8bit\r\n\r\n",
        );
        out.extend_from_slice(&opened.data);
    }
    Some((
        out,
        Protection {
            encrypted: true,
            signed: opened.signed,
            signed_by: opened.signed_by,
            problem: String::new(),
        },
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn key_is_generated_and_read_back() {
        let key = generate("Kai Muster", "Kai@Mail42.example").unwrap();
        assert!(key
            .secret
            .starts_with("-----BEGIN PGP PRIVATE KEY BLOCK-----"));
        assert!(key
            .public
            .starts_with("-----BEGIN PGP PUBLIC KEY BLOCK-----"));
        assert_eq!(key.fingerprint.len(), 40);
        let info = read_public(&key.public).unwrap();
        assert_eq!(info.fingerprint, key.fingerprint);
        assert_eq!(info.user_ids, vec!["Kai Muster <Kai@Mail42.example>"]);
        assert_eq!(info.emails, vec!["kai@mail42.example"]);
        assert_eq!(
            public_of_secret(&key.secret).unwrap().fingerprint,
            key.fingerprint
        );
        assert!(generate("Kai", "keine adresse").is_err());
        assert!(read_public("kein Schlüssel").is_err());
        // Ein geheimer Schlüssel darf nicht als öffentlicher durchgehen.
        assert!(read_public(&key.secret).is_err());
    }

    #[test]
    fn mail_is_encrypted_signed_and_opened() {
        let kai = generate("Kai", "kai@mail42.example").unwrap();
        let anna = generate("Anna", "anna@bau-schmidt.example").unwrap();
        let eve = generate("Eve", "eve@fremd.example").unwrap();
        let text = "Angebot über 12 Kameras, vertraulich. Grüße aus Köln".as_bytes();

        let sealed = seal(
            &[anna.public.clone(), kai.public.clone()],
            Some(&kai.secret),
            text,
        )
        .unwrap();
        assert!(sealed.starts_with("-----BEGIN PGP MESSAGE-----"));
        assert!(!sealed.contains("Kameras"));

        // Anna kann lesen und sieht, dass Kai unterschrieben hat.
        let opened = open(
            Some(&anna.secret),
            &[eve.public.clone(), kai.public.clone()],
            &sealed,
        )
        .unwrap();
        assert_eq!(opened.data, text);
        assert!(opened.signed);
        assert_eq!(opened.signed_by.as_deref(), Some(kai.fingerprint.as_str()));
        // Kai kann seine eigene Mail im Gesendet-Ordner auch lesen.
        assert_eq!(open(Some(&kai.secret), &[], &sealed).unwrap().data, text);
        // Ohne Kais Schlüssel bleibt die Unterschrift unbestätigt.
        let unknown = open(
            Some(&anna.secret),
            std::slice::from_ref(&eve.public),
            &sealed,
        )
        .unwrap();
        assert!(unknown.signed);
        assert_eq!(unknown.signed_by, None);
        // Eve kann nichts lesen.
        assert!(open(Some(&eve.secret), &[], &sealed).is_err());
        assert!(open(None, &[], &sealed).is_err());
    }

    #[test]
    fn unsigned_and_only_signed_messages() {
        let kai = generate("Kai", "kai@mail42.example").unwrap();
        let anna = generate("Anna", "anna@bau-schmidt.example").unwrap();
        let plain = seal(
            std::slice::from_ref(&anna.public),
            None,
            b"ohne Unterschrift",
        )
        .unwrap();
        let opened = open(
            Some(&anna.secret),
            std::slice::from_ref(&kai.public),
            &plain,
        )
        .unwrap();
        assert_eq!(opened.data, b"ohne Unterschrift");
        assert!(!opened.signed);

        let only_signed = seal(&[], Some(&kai.secret), b"nur unterschrieben").unwrap();
        let opened = open(None, std::slice::from_ref(&kai.public), &only_signed).unwrap();
        assert_eq!(opened.data, b"nur unterschrieben");
        assert_eq!(opened.signed_by.as_deref(), Some(kai.fingerprint.as_str()));
        assert_eq!(
            open(None, std::slice::from_ref(&anna.public), &only_signed)
                .unwrap()
                .signed_by,
            None
        );

        assert!(seal(&[], None, b"x").is_err());
        assert!(open(Some(&kai.secret), &[], "kein PGP").is_err());
    }

    /// Probe gegen GnuPG, das auch hinter Thunderbird-Alternativen und Outlook-Erweiterungen steckt.
    /// Läuft nur von Hand: `cargo test -p mail42-core --lib gnupg -- --ignored`.
    #[test]
    #[ignore]
    fn works_with_gnupg() {
        use std::process::{Command, Stdio};
        let dir = tempfile::tempdir().unwrap();
        let home = dir.path().join("gnupg");
        std::fs::create_dir(&home).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&home, std::fs::Permissions::from_mode(0o700)).unwrap();
        }
        let gpg = |args: &[&str], input: &str| {
            use std::io::Write;
            let mut child = Command::new("gpg")
                .arg("--homedir")
                .arg(&home)
                .args([
                    "--batch",
                    "--yes",
                    "--trust-model",
                    "always",
                    "--pinentry-mode",
                    "loopback",
                    "--passphrase",
                    "",
                ])
                .args(args)
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .spawn()
                .unwrap();
            child
                .stdin
                .take()
                .unwrap()
                .write_all(input.as_bytes())
                .unwrap();
            let out = child.wait_with_output().unwrap();
            assert!(
                out.status.success(),
                "gpg {args:?}: {}",
                String::from_utf8_lossy(&out.stderr)
            );
            (
                String::from_utf8_lossy(&out.stdout).to_string(),
                String::from_utf8_lossy(&out.stderr).to_string(),
            )
        };
        let kai = generate("Kai", "kai@mail42.example").unwrap();
        // GnuPG bekommt einen eigenen Schlüssel und Kais öffentlichen.
        gpg(
            &[
                "--quick-generate-key",
                "Anna <anna@bau-schmidt.example>",
                "default",
                "default",
                "never",
            ],
            "",
        );
        gpg(&["--import"], &kai.public);
        let anna_public = gpg(&["--armor", "--export", "anna@bau-schmidt.example"], "").0;
        let anna = read_public(&anna_public).unwrap();
        assert_eq!(anna.emails, vec!["anna@bau-schmidt.example"]);

        // Mail42 an GnuPG: verschlüsselt und unterschrieben.
        let sealed = seal(
            std::slice::from_ref(&anna_public),
            Some(&kai.secret),
            "Hallo Anna, Grüße".as_bytes(),
        )
        .unwrap();
        let (text, log) = gpg(&["--decrypt"], &sealed);
        assert_eq!(text, "Hallo Anna, Grüße");
        assert!(log.contains("Good signature"), "{log}");

        // GnuPG an Mail42: verschlüsselt und unterschrieben.
        let from_gpg = gpg(
            &[
                "--armor",
                "--sign",
                "--encrypt",
                "-r",
                "kai@mail42.example",
                "-u",
                "anna@bau-schmidt.example",
            ],
            "Hallo Kai, Grüße zurück",
        )
        .0;
        let opened = open(
            Some(&kai.secret),
            std::slice::from_ref(&anna_public),
            &from_gpg,
        )
        .unwrap();
        assert_eq!(opened.data, "Hallo Kai, Grüße zurück".as_bytes());
        assert_eq!(opened.signed_by.as_deref(), Some(anna.fingerprint.as_str()));

        // Kais geheimer Schlüssel lässt sich in GnuPG einlesen (Umzug auf ein anderes Programm).
        gpg(&["--import"], &kai.secret);
    }

    #[test]
    fn encrypted_mails_become_readable_mails() {
        let kai = generate("Kai", "kai@mail42.example").unwrap();
        let anna = generate("Anna", "anna@bau-schmidt.example").unwrap();
        let inner = "Subject: Angebot Kameras\r\nContent-Type: multipart/mixed; boundary=\"x\"\r\n\r\n--x\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nGeheime Grüße aus Köln\r\n--x\r\nContent-Type: application/pdf; name=\"plan.pdf\"\r\nContent-Disposition: attachment; filename=\"plan.pdf\"\r\nContent-Transfer-Encoding: base64\r\n\r\nJVBERi0=\r\n--x--\r\n";
        let sealed = seal(
            std::slice::from_ref(&kai.public),
            Some(&anna.secret),
            inner.as_bytes(),
        )
        .unwrap();
        let raw = format!(
            "From: Anna <anna@bau-schmidt.example>\r\nTo: kai@mail42.example\r\nSubject: ...\r\nDate: Wed, 2 Dec 2026 10:00:00 +0100\r\nMIME-Version: 1.0\r\nContent-Type: multipart/encrypted;\r\n protocol=\"application/pgp-encrypted\"; boundary=\"enc\"\r\n\r\n--enc\r\nContent-Type: application/pgp-encrypted\r\n\r\nVersion: 1\r\n--enc\r\nContent-Type: application/octet-stream; name=\"encrypted.asc\"\r\n\r\n{sealed}\r\n--enc--\r\n"
        );
        let (plain, protection) = unwrap_mail(
            raw.as_bytes(),
            Some(&kai.secret),
            std::slice::from_ref(&anna.public),
        )
        .unwrap();
        assert!(protection.encrypted && protection.signed);
        assert_eq!(
            protection.signed_by.as_deref(),
            Some(anna.fingerprint.as_str())
        );
        assert_eq!(protection.problem, "");
        let m = crate::mime::parse(&plain).unwrap();
        assert_eq!(m.subject(), Some("Angebot Kameras"));
        assert_eq!(
            m.from().unwrap().first().unwrap().address(),
            Some("anna@bau-schmidt.example")
        );
        assert!(m.body_text(0).unwrap().contains("Geheime Grüße aus Köln"));
        assert_eq!(crate::mime::attachment_list(&plain).len(), 1);

        // Ohne passenden Schlüssel bleibt die Mail, wie sie ist, mit einem klaren Satz dazu.
        let (same, protection) = unwrap_mail(raw.as_bytes(), None, &[]).unwrap();
        assert_eq!(same, raw.as_bytes());
        assert!(protection.encrypted);
        assert!(protection.problem.contains("kein eigener Schlüssel"));
        let (_, protection) = unwrap_mail(raw.as_bytes(), Some(&anna.secret), &[]).unwrap();
        assert!(protection.problem.contains("nicht entschlüsseln"));

        // PGP-Text mitten im normalen Mailtext.
        let sealed = seal(
            std::slice::from_ref(&kai.public),
            None,
            "Kurz und geheim: 4711".as_bytes(),
        )
        .unwrap();
        let raw = format!("From: anna@bau-schmidt.example\nTo: kai@mail42.example\nSubject: Code\nContent-Type: text/plain\n\nHallo,\n\n{sealed}\n");
        let (plain, protection) = unwrap_mail(raw.as_bytes(), Some(&kai.secret), &[]).unwrap();
        assert!(protection.encrypted && !protection.signed);
        let m = crate::mime::parse(&plain).unwrap();
        assert_eq!(m.subject(), Some("Code"));
        assert_eq!(m.body_text(0).unwrap().trim(), "Kurz und geheim: 4711");

        // Normale Mails bleiben unberührt.
        assert!(unwrap_mail(
            b"From: a@b.example\r\nSubject: Hallo\r\n\r\nNur Text\r\n",
            Some(&kai.secret),
            &[]
        )
        .is_none());
    }
}
