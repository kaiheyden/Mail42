//! Die Stimme von Big Thought: eine natürliche Stimme aus dem Netz (OpenAI oder ElevenLabs).
//! Ohne Schlüssel spricht die eingebaute Stimme des Geräts (die Oberfläche übernimmt das).
//! Der Text, der vorgelesen wird, geht dafür an den gewählten Anbieter.

use crate::error::{Mail42Error, Result};
use std::io::Read;

pub(crate) const PROVIDER_SETTING: &str = "voice_provider";
pub(crate) const VOICE_SETTING: &str = "voice_name";
pub(crate) const OPENAI_SECRET_ID: i64 = -1_000_000_047;
pub(crate) const ELEVEN_SECRET_ID: i64 = -1_000_000_048;
pub(crate) const OPENAI_URL: &str = "https://api.openai.com";
pub(crate) const ELEVEN_URL: &str = "https://api.elevenlabs.io";

/// Vorgabe-Stimmen: bei OpenAI „onyx“ (ruhig, tief), bei ElevenLabs „George“ (mehrsprachig).
pub(crate) const OPENAI_VOICE: &str = "onyx";
pub(crate) const ELEVEN_VOICE: &str = "JBFqnCBsd6RMkjVDRZzb";

/// Mehr liest Big Thought am Stück nicht vor (spart Kosten; lange Antworten stehen ja da).
const MAX_CHARS: usize = 1800;

/// Text zum Vorlesen: ohne Markdown-Zeichen, Links und Aufzählungszeichen, nicht zu lang.
pub(crate) fn speakable(text: &str) -> String {
    let mut out = String::new();
    for line in text.lines() {
        let l = line
            .trim()
            .trim_start_matches(['#', '-', '*', '•', '>'])
            .trim();
        if l.is_empty() {
            continue;
        }
        let l: String = l
            .replace("**", "")
            .replace('*', "")
            .replace('`', "")
            .replace('_', " ");
        let l = l
            .split_whitespace()
            .filter(|w| !w.starts_with("http://") && !w.starts_with("https://"))
            .collect::<Vec<_>>()
            .join(" ");
        if !out.is_empty() {
            out.push(if out.ends_with(['.', '!', '?', ':']) {
                ' '
            } else {
                '.'
            });
            if !out.ends_with(' ') {
                out.push(' ');
            }
        }
        out.push_str(&l);
    }
    if out.chars().count() > MAX_CHARS {
        let cut: String = out.chars().take(MAX_CHARS).collect();
        let end = cut
            .rfind(['.', '!', '?'])
            .map(|i| i + 1)
            .unwrap_or(cut.len());
        out = cut[..end].to_string();
    }
    out
}

fn audio(result: std::result::Result<ureq::Response, ureq::Error>, who: &str) -> Result<Vec<u8>> {
    match result {
        Ok(r) => {
            let mut data = vec![];
            r.into_reader()
                .take(20_000_000)
                .read_to_end(&mut data)
                .map_err(|e| Mail42Error::Connection(format!("{who}: {e}")))?;
            if data.is_empty() {
                return Err(Mail42Error::Connection(format!(
                    "{who} hat keinen Ton geschickt."
                )));
            }
            Ok(data)
        }
        Err(ureq::Error::Status(code, response)) => Err(voice_error(who, code, &response.into_string().unwrap_or_default())),
        Err(_) => Err(Mail42Error::Connection(format!(
            "{who} ist nicht erreichbar. Bitte die Internetverbindung prüfen."
        ))),
    }
}

/// Fehler des Sprachdienstes in einen Satz mit dem echten Grund übersetzen (Kai: „keine Credits“, obwohl
/// Guthaben da ist). OpenAI schickt `error.code`, z. B. insufficient_quota, rate_limit_exceeded,
/// model_not_found; die Originalmeldung hängt immer kurz dran.
pub(crate) fn voice_error(who: &str, code: u16, body: &str) -> Mail42Error {
    let parsed: serde_json::Value = serde_json::from_str(body).unwrap_or_default();
    let kind = parsed["error"]["code"].as_str().or_else(|| parsed["error"]["type"].as_str()).unwrap_or("");
    let original: String = parsed["error"]["message"]
        .as_str()
        .or_else(|| parsed["detail"]["message"].as_str())
        .or_else(|| parsed["error"].as_str())
        .unwrap_or(body)
        .chars()
        .take(220)
        .collect();
    let why = match (code, kind) {
        (429, "insufficient_quota") => format!(
            "{who} meldet „kein Guthaben“ für das Projekt dieses Schlüssels. Liegt das Guthaben in einer anderen Organisation, oder hat das Projekt ein Ausgabenlimit (Settings > Limits), lehnt {who} ab, obwohl Guthaben angezeigt wird. Am einfachsten: im selben Konto unter API keys einen neuen Schlüssel im Projekt mit dem Guthaben anlegen."
        ),
        (429, _) => format!("{who} meldet zu viele Anfragen in kurzer Zeit. Bitte gleich noch einmal versuchen."),
        (401, _) => format!("{who} kennt diesen Schlüssel nicht (abgelaufen, gelöscht oder unvollständig kopiert)."),
        (403, _) | (404, "model_not_found") => format!(
            "Der Schlüssel darf das Sprachmodell nicht nutzen. Im Projekt des Schlüssels unter Limits > Model usage das Modell gpt-4o-mini-tts erlauben oder einen Schlüssel mit allen Rechten (Permissions: All) anlegen."
        ),
        _ => format!("{who} hat nicht vorgelesen (Fehler {code})."),
    };
    let text = if original.trim().is_empty() { why } else { format!("{why} Meldung von {who}: {}", original.trim()) };
    if code == 401 || code == 403 { Mail42Error::Authentication(text) } else { Mail42Error::Connection(text) }
}

/// OpenAI: Text zu MP3.
pub(crate) fn speak_openai(base: &str, key: &str, voice: &str, text: &str) -> Result<Vec<u8>> {
    let body = serde_json::json!({
        "model": "gpt-4o-mini-tts",
        "voice": if voice.trim().is_empty() { OPENAI_VOICE } else { voice.trim() },
        "input": text,
        "response_format": "mp3",
        "instructions": "Sprich Deutsch, ruhig, freundlich und klar, wie ein gelassener Assistent.",
    });
    let r = crate::ai::agent()?
        .post(&format!("{}/v1/audio/speech", base.trim_end_matches('/')))
        .set("Authorization", &format!("Bearer {}", key.trim()))
        .set("Content-Type", "application/json")
        .send_string(&body.to_string());
    audio(r, "OpenAI")
}

/// ElevenLabs: Text zu MP3.
pub(crate) fn speak_eleven(base: &str, key: &str, voice: &str, text: &str) -> Result<Vec<u8>> {
    let voice = if voice.trim().is_empty() {
        ELEVEN_VOICE
    } else {
        voice.trim()
    };
    if !voice.chars().all(|c| c.is_ascii_alphanumeric()) {
        return Err(Mail42Error::InvalidInput(
            "Die Stimmen-Kennung von ElevenLabs besteht nur aus Buchstaben und Ziffern.".into(),
        ));
    }
    let body = serde_json::json!({ "text": text, "model_id": "eleven_multilingual_v2" });
    let r = crate::ai::agent()?
        .post(&format!(
            "{}/v1/text-to-speech/{voice}?output_format=mp3_44100_128",
            base.trim_end_matches('/')
        ))
        .set("xi-api-key", key.trim())
        .set("Content-Type", "application/json")
        .send_string(&body.to_string());
    audio(r, "ElevenLabs")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn text_is_cleaned_for_reading_aloud() {
        let s =
            speakable("**Heute:**\n- 09:00 Wartung\n- Mail an Anna https://example.com\n\n# Ende");
        assert_eq!(s, "Heute: 09:00 Wartung. Mail an Anna. Ende");
        let long = "Satz eins. ".repeat(400);
        assert!(speakable(&long).chars().count() <= MAX_CHARS);
        assert!(speakable(&long).ends_with('.'));
    }

    #[test]
    fn openai_gets_key_voice_and_text_and_the_sound_comes_back() {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://127.0.0.1:{}", listener.local_addr().unwrap().port());
        let server = std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut seen = Vec::new();
            let mut buf = [0u8; 4096];
            loop {
                let n = stream.read(&mut buf).unwrap();
                seen.extend_from_slice(&buf[..n]);
                let t = String::from_utf8_lossy(&seen).to_string();
                if let Some(h) = t.find("\r\n\r\n") {
                    let len = t
                        .lines()
                        .find_map(|l| {
                            l.to_lowercase()
                                .strip_prefix("content-length:")
                                .map(|v| v.trim().parse::<usize>().unwrap())
                        })
                        .unwrap_or(0);
                    if seen.len() >= h + 4 + len || n == 0 {
                        break;
                    }
                }
            }
            stream
                .write_all(
                    b"HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nContent-Length: 4\r\n\r\nID3x",
                )
                .unwrap();
            String::from_utf8_lossy(&seen).to_string()
        });
        let sound = speak_openai(&url, "sk-test", "", "Hallo Kai").unwrap();
        assert_eq!(sound, b"ID3x");
        let req = server.join().unwrap();
        assert!(req.starts_with("POST /v1/audio/speech "));
        assert!(req.to_lowercase().contains("authorization: bearer sk-test"));
        assert!(req.contains("\"voice\":\"onyx\"") && req.contains("Hallo Kai"));
    }
}

#[cfg(test)]
mod error_tests {
    #[test]
    fn names_the_real_reason() {
        let e = super::voice_error("OpenAI", 429, r#"{"error":{"message":"You exceeded your current quota","type":"insufficient_quota","code":"insufficient_quota"}}"#);
        let t = e.to_string();
        assert!(t.contains("Projekt") && t.contains("You exceeded your current quota"), "{t}");
        let t = super::voice_error("OpenAI", 403, r#"{"error":{"message":"Project does not have access to model gpt-4o-mini-tts","code":"model_not_found"}}"#).to_string();
        assert!(t.contains("gpt-4o-mini-tts erlauben"), "{t}");
    }
}
