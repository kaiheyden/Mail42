//! Deep Thought mit Werkzeugen: ein kleiner MCP-Client (Model Context Protocol, „Streamable HTTP“).
//!
//! Damit kann Deep Thought über den eigenen Postfach-Server der Firma Mails suchen, lesen und
//! Entwürfe anlegen. Adresse und Schlüssel trägt der Nutzer in den Einstellungen ein; der Schlüssel
//! liegt im Schlüsselbund des Geräts. Die KI bekommt nur Werkzeug-Beschreibungen und Ergebnisse,
//! niemals den Schlüssel. Werkzeuge, die etwas verschicken, löschen oder verschieben, führt Mail42
//! erst nach ausdrücklicher Bestätigung aus.

use std::sync::Arc;
use std::time::Duration;

use serde_json::{json, Value};

use crate::error::{Mail42Error, Result};

/// Einstellung mit der Adresse des Postfach-Servers (MCP).
pub(crate) const URL_SETTING: &str = "mcp_url";
/// Schlüsselbund-Platz für den Zugangsschlüssel des Postfach-Servers.
pub(crate) const SECRET_ID: i64 = -1_000_000_045;
pub(crate) const PROTOCOL_VERSION: &str = "2025-06-18";
/// So viel Text eines Werkzeug-Ergebnisses geht höchstens an die KI.
const MAX_RESULT_CHARS: usize = 40_000;

/// Ein Werkzeug des Servers, so wie die KI es sieht.
#[derive(Debug, Clone)]
pub(crate) struct Tool {
    pub name: String,
    pub description: String,
    pub schema: Value,
}

pub(crate) fn check_url(url: &str) -> Result<()> {
    let url = url.trim();
    if url.is_empty() {
        return Ok(());
    }
    if !(url.starts_with("https://") || url.starts_with("http://"))
        || url.contains(char::is_whitespace)
    {
        return Err(Mail42Error::InvalidInput(
            "Die Adresse des Postfach-Servers muss mit https:// beginnen.".into(),
        ));
    }
    Ok(())
}

/// Werkzeuge, die nach außen wirken oder etwas entfernen, brauchen eine Bestätigung im Chat.
/// Lesen, Suchen und Entwürfe anlegen laufen ohne Rückfrage.
pub(crate) fn needs_confirmation(tool: &str) -> bool {
    let t = tool.to_lowercase();
    [
        "send",
        "schedule",
        "delete",
        "remove",
        "move",
        "flag",
        "mark",
        "cancel",
        "create_folder",
        "upload",
        "set_",
        "forward",
        "reply",
    ]
    .iter()
    .any(|w| t.contains(w))
        && !t.starts_with("draft")
}

/// Ein Satz für die Rückfrage: was genau passieren soll.
pub(crate) fn describe(tool: &str, args: &Value) -> String {
    let get = |k: &str| {
        args.get(k)
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .trim()
            .to_string()
    };
    let list = |k: &str| match args.get(k) {
        Some(Value::Array(a)) => a
            .iter()
            .filter_map(|v| v.as_str())
            .collect::<Vec<_>>()
            .join(", "),
        Some(Value::String(s)) => s.clone(),
        _ => String::new(),
    };
    let t = tool.to_lowercase();
    if t.contains("send") || t.contains("schedule") {
        let to = list("to");
        let subject = get("subject");
        let mut s = String::from("Mail jetzt senden");
        if !to.is_empty() {
            s.push_str(&format!(" an {to}"));
        }
        if !subject.is_empty() {
            s.push_str(&format!(", Betreff „{subject}“"));
        }
        if t.contains("schedule") {
            let at = get("send_at");
            if !at.is_empty() {
                s.push_str(&format!(", geplant für {at}"));
            }
        }
        return s + ".";
    }
    if t.contains("delete") {
        return "Mail löschen.".into();
    }
    if t.contains("move") {
        let folder = get("target_folder");
        return if folder.is_empty() {
            "Mail verschieben.".into()
        } else {
            format!("Mail nach „{folder}“ verschieben.")
        };
    }
    // Allgemein: Name des Werkzeugs und die wichtigsten Angaben.
    let mut parts = Vec::new();
    if let Value::Object(map) = args {
        for (k, v) in map.iter().take(4) {
            let shown = match v {
                Value::String(s) => s.chars().take(60).collect::<String>(),
                other => other.to_string().chars().take(60).collect(),
            };
            parts.push(format!("{k}: {shown}"));
        }
    }
    if parts.is_empty() {
        format!("„{tool}“ ausführen.")
    } else {
        format!("„{tool}“ ausführen ({}).", parts.join(", "))
    }
}

/// Verbindung zu einem MCP-Server über HTTP.
pub(crate) struct Client {
    url: String,
    token: String,
    session: Option<String>,
    next_id: u64,
    agent: ureq::Agent,
}

impl Client {
    pub(crate) fn connect(url: &str, token: &str) -> Result<Self> {
        let url = url.trim();
        if url.is_empty() {
            return Err(Mail42Error::InvalidInput(
                "Der Postfach-Server ist noch nicht eingetragen.".into(),
            ));
        }
        check_url(url)?;
        let tls = native_tls::TlsConnector::new()
            .map_err(|e| Mail42Error::Connection(format!("Verschlüsselung: {e}")))?;
        let agent = ureq::AgentBuilder::new()
            .user_agent(crate::USER_AGENT)
            .tls_connector(Arc::new(tls))
            .timeout_connect(Duration::from_secs(15))
            .timeout(Duration::from_secs(90))
            .redirects(0)
            .build();
        let mut client = Client {
            url: url.to_string(),
            token: token.trim().to_string(),
            session: None,
            next_id: 1,
            agent,
        };
        client.rpc(
            "initialize",
            json!({
                "protocolVersion": PROTOCOL_VERSION,
                "capabilities": {},
                "clientInfo": { "name": "Mail42", "version": env!("CARGO_PKG_VERSION") },
            }),
        )?;
        client.send("notifications/initialized", None)?;
        Ok(client)
    }

    /// Alle Werkzeuge des Servers (auch über mehrere Seiten).
    pub(crate) fn tools(&mut self) -> Result<Vec<Tool>> {
        let mut out = Vec::new();
        let mut cursor: Option<String> = None;
        for _ in 0..20 {
            let params = match &cursor {
                Some(c) => json!({ "cursor": c }),
                None => json!({}),
            };
            let result = self.rpc("tools/list", params)?;
            for t in result["tools"].as_array().cloned().unwrap_or_default() {
                let name = t["name"].as_str().unwrap_or_default().to_string();
                if name.is_empty() {
                    continue;
                }
                let schema = match t.get("inputSchema") {
                    Some(s) if s.is_object() => s.clone(),
                    _ => json!({ "type": "object", "properties": {} }),
                };
                out.push(Tool {
                    name,
                    description: t["description"].as_str().unwrap_or_default().to_string(),
                    schema,
                });
            }
            cursor = result["nextCursor"].as_str().map(str::to_string);
            if cursor.is_none() {
                break;
            }
        }
        Ok(out)
    }

    /// Ruft ein Werkzeug auf. Ergebnis: Text und ob der Server einen Fehler meldet.
    pub(crate) fn call(&mut self, name: &str, args: &Value) -> Result<(String, bool)> {
        let args = if args.is_object() {
            args.clone()
        } else {
            json!({})
        };
        let result = self.rpc("tools/call", json!({ "name": name, "arguments": args }))?;
        let mut text = String::new();
        for block in result["content"].as_array().cloned().unwrap_or_default() {
            match block["type"].as_str() {
                Some("text") => {
                    if !text.is_empty() {
                        text.push('\n');
                    }
                    text.push_str(block["text"].as_str().unwrap_or_default());
                }
                Some("resource") => {
                    if let Some(t) = block["resource"]["text"].as_str() {
                        text.push('\n');
                        text.push_str(t);
                    }
                }
                Some(other) => text.push_str(&format!("\n[{other}]")),
                None => {}
            }
        }
        if text.is_empty() {
            if let Some(s) = result.get("structuredContent") {
                text = s.to_string();
            }
        }
        if text.chars().count() > MAX_RESULT_CHARS {
            text = text.chars().take(MAX_RESULT_CHARS).collect::<String>() + "\n[… gekürzt]";
        }
        Ok((text, result["isError"].as_bool().unwrap_or(false)))
    }

    fn rpc(&mut self, method: &str, params: Value) -> Result<Value> {
        let id = self.next_id;
        self.next_id += 1;
        let answer = self.send(method, Some((id, params)))?.ok_or_else(|| {
            Mail42Error::Connection("Der Postfach-Server hat nicht geantwortet.".into())
        })?;
        if let Some(err) = answer.get("error") {
            let msg = err["message"].as_str().unwrap_or("unbekannter Fehler");
            return Err(Mail42Error::Connection(format!("Postfach-Server: {msg}")));
        }
        Ok(answer["result"].clone())
    }

    /// Schickt eine Anfrage (mit Nummer) oder eine Mitteilung (ohne) und liest die Antwort,
    /// die als JSON oder als Ereignisstrom (text/event-stream) kommen kann.
    fn send(&mut self, method: &str, call: Option<(u64, Value)>) -> Result<Option<Value>> {
        let body = match &call {
            Some((id, params)) => {
                json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params })
            }
            None => json!({ "jsonrpc": "2.0", "method": method }),
        };
        let mut request = self
            .agent
            .post(&self.url)
            .set("Content-Type", "application/json")
            .set("Accept", "application/json, text/event-stream")
            .set("MCP-Protocol-Version", PROTOCOL_VERSION);
        if !self.token.is_empty() {
            request = request.set("Authorization", &format!("Bearer {}", self.token));
        }
        if let Some(s) = &self.session {
            request = request.set("Mcp-Session-Id", s);
        }
        let response = match request.send_string(&body.to_string()) {
            Ok(r) => r,
            Err(ureq::Error::Status(code @ (401 | 403), r)) => {
                let detail = crate::mcp_auth::describe_status(code, r);
                return Err(Mail42Error::Authentication(if self.token.is_empty() {
                    format!("Der Postfach-Server lässt Mail42 nicht hinein ({detail}).")
                } else {
                    format!("Der Postfach-Server lehnt den Schlüssel ab ({detail}). Ein alter fester Schlüssel lässt sich in den Einstellungen löschen.")
                }));
            }
            Err(ureq::Error::Status(404, _)) if self.session.is_some() => {
                return Err(Mail42Error::Connection(
                    "Die Sitzung beim Postfach-Server ist abgelaufen. Bitte noch einmal fragen."
                        .into(),
                ))
            }
            Err(ureq::Error::Status(code, r)) => {
                return Err(Mail42Error::Connection(format!(
                    "Der Postfach-Server antwortet mit {}.",
                    crate::mcp_auth::describe_status(code, r)
                )))
            }
            Err(_) => {
                return Err(Mail42Error::Connection(
                    "Der Postfach-Server ist nicht erreichbar. Bitte Adresse und Internet prüfen."
                        .into(),
                ))
            }
        };
        if let Some(s) = response.header("mcp-session-id") {
            self.session = Some(s.to_string());
        }
        let Some((id, _)) = call else {
            return Ok(None);
        };
        let stream = response.content_type().contains("event-stream");
        let text = response.into_string().map_err(|_| {
            Mail42Error::Connection("Antwort des Postfach-Servers ließ sich nicht lesen.".into())
        })?;
        Ok(find_answer(&text, id, stream))
    }
}

/// Sucht in der Antwort die Nachricht mit unserer Nummer.
fn find_answer(text: &str, id: u64, stream: bool) -> Option<Value> {
    let matches = |v: &Value| v.get("id").and_then(Value::as_u64) == Some(id);
    if !stream {
        let v: Value = serde_json::from_str(text).ok()?;
        return match v {
            Value::Array(items) => items.into_iter().find(matches),
            v => Some(v),
        };
    }
    // Ereignisstrom: Datenzeilen eines Ereignisses gehören zusammen, Leerzeile beendet es.
    let mut data = String::new();
    let mut found = None;
    for line in text.lines().chain(std::iter::once("")) {
        if let Some(rest) = line.strip_prefix("data:") {
            if !data.is_empty() {
                data.push('\n');
            }
            data.push_str(rest.trim_start());
        } else if line.trim().is_empty() && !data.is_empty() {
            if let Ok(v) = serde_json::from_str::<Value>(&data) {
                if matches(&v) {
                    found = Some(v);
                }
            }
            data.clear();
        }
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn answers_come_as_json_or_as_event_stream() {
        let plain = r#"{"jsonrpc":"2.0","id":3,"result":{"ok":true}}"#;
        assert_eq!(find_answer(plain, 3, false).unwrap()["result"]["ok"], true);
        let stream = "event: message\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\"}\n\nevent: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\n data: \"result\":{\"tools\":[]}}\n\n";
        // Zweite Datenzeile mit führendem Leerzeichen ist kein „data:“ – darum steht hier ein gültiges Beispiel:
        let stream_ok = "event: message\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\"}\n\nevent: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\ndata: \"result\":{\"tools\":[]}}\n\n";
        assert!(find_answer(stream, 7, true).is_none());
        assert!(find_answer(stream_ok, 7, true).unwrap()["result"]["tools"].is_array());
    }

    #[test]
    fn sending_and_deleting_need_a_yes_reading_and_drafts_do_not() {
        for t in [
            "send_email",
            "send_draft",
            "schedule_email",
            "delete_email",
            "move_email",
            "flag_email",
            "mark_read",
            "set_signature",
        ] {
            assert!(needs_confirmation(t), "{t}");
        }
        for t in [
            "list_emails",
            "read_email",
            "search_emails",
            "draft_email",
            "find_contact",
            "list_templates",
            "read_thread",
            "get_profile",
        ] {
            assert!(!needs_confirmation(t), "{t}");
        }
        let s = describe(
            "send_email",
            &json!({ "to": ["anna@example.com"], "subject": "Angebot" }),
        );
        assert_eq!(
            s,
            "Mail jetzt senden an anna@example.com, Betreff „Angebot“."
        );
    }

    #[test]
    fn a_fake_server_lists_and_runs_tools_with_session_and_key() {
        use std::io::{Read, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!(
            "http://127.0.0.1:{}/mcp",
            listener.local_addr().unwrap().port()
        );
        let server = std::thread::spawn(move || {
            let mut seen = Vec::new();
            for _ in 0..4 {
                let (mut stream, _) = listener.accept().unwrap();
                let mut buf = Vec::new();
                let mut chunk = [0u8; 4096];
                loop {
                    let n = stream.read(&mut chunk).unwrap();
                    buf.extend_from_slice(&chunk[..n]);
                    let text = String::from_utf8_lossy(&buf).to_string();
                    if let Some(end) = text.find("\r\n\r\n") {
                        let len = text
                            .lines()
                            .find_map(|l| {
                                l.to_lowercase()
                                    .strip_prefix("content-length:")
                                    .map(|v| v.trim().parse::<usize>().unwrap())
                            })
                            .unwrap_or(0);
                        if buf.len() >= end + 4 + len || n == 0 {
                            break;
                        }
                    }
                }
                let request = String::from_utf8_lossy(&buf).to_string();
                let body: Value =
                    serde_json::from_str(request.split("\r\n\r\n").nth(1).unwrap()).unwrap();
                let (status, ctype, answer) = match body["method"].as_str().unwrap() {
                    "initialize" => ("200 OK", "application/json", json!({"jsonrpc":"2.0","id":body["id"],"result":{"protocolVersion":PROTOCOL_VERSION}}).to_string()),
                    "notifications/initialized" => ("202 Accepted", "application/json", String::new()),
                    "tools/list" => ("200 OK", "text/event-stream", format!("event: message\ndata: {}\n\n", json!({"jsonrpc":"2.0","id":body["id"],"result":{"tools":[{"name":"search_emails","description":"Mails suchen","inputSchema":{"type":"object","properties":{"query":{"type":"string"}}}}]}}))),
                    _ => ("200 OK", "application/json", json!({"jsonrpc":"2.0","id":body["id"],"result":{"content":[{"type":"text","text":"2 Mails von Anna"}]}}).to_string()),
                };
                let reply = format!(
                    "HTTP/1.1 {status}\r\nContent-Type: {ctype}\r\nMcp-Session-Id: abc123\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{answer}",
                    answer.len()
                );
                stream.write_all(reply.as_bytes()).unwrap();
                seen.push(request);
            }
            seen
        });
        let mut client = Client::connect(&url, "geheim").unwrap();
        let tools = client.tools().unwrap();
        assert_eq!(tools.len(), 1);
        assert_eq!(tools[0].name, "search_emails");
        let (text, error) = client
            .call("search_emails", &json!({"query":"Anna"}))
            .unwrap();
        assert_eq!(text, "2 Mails von Anna");
        assert!(!error);
        let seen = server.join().unwrap();
        assert!(seen[0]
            .to_lowercase()
            .contains("authorization: bearer geheim"));
        assert!(!seen[0].to_lowercase().contains("mcp-session-id"));
        assert!(seen[2].to_lowercase().contains("mcp-session-id: abc123"));
        assert!(seen[3].contains("\"name\":\"search_emails\""));
    }
}
