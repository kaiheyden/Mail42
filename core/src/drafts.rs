//! Gespeicherte Entwürfe: Die Mail selbst liegt im Ordner „Entwürfe“ auf dem Server.
//! Zusätzlich merkt sich dieses Gerät, wie der Entwurf entstanden ist (Antwort auf welche Mail,
//! welche Dateien hängen an), damit er sich genau so wieder öffnen lässt.

use crate::model::{Draft, DraftAttachment, DraftKind};
use crate::store::Store;

const FIELD: char = '\u{1f}';
const ITEM: char = '\u{1e}';

fn key(message_id_header: &str) -> String {
    format!(
        "draft:{}",
        message_id_header.trim_matches(|c| c == '<' || c == '>' || c == ' ')
    )
}

fn kind_name(kind: DraftKind) -> &'static str {
    match kind {
        DraftKind::New => "new",
        DraftKind::Reply => "reply",
        DraftKind::ReplyAll => "reply-all",
        DraftKind::Forward => "forward",
        DraftKind::Edit => "edit",
    }
}

fn clean(s: &str) -> String {
    s.replace([FIELD, ITEM], " ")
}

pub(crate) fn remember(
    store: &Store,
    message_id_header: &str,
    draft: &Draft,
) -> crate::error::Result<()> {
    let attachments = draft
        .attachments
        .iter()
        .map(|a| {
            format!(
                "{}{ITEM}{}{ITEM}{}{ITEM}{}",
                clean(&a.name),
                clean(&a.path),
                a.original_index,
                clean(&a.size_label)
            )
        })
        .collect::<Vec<_>>()
        .join(&format!("{ITEM}{ITEM}"));
    let fields = [
        kind_name(draft.kind).to_string(),
        draft.original_id.to_string(),
        clean(&draft.to),
        clean(&draft.cc),
        clean(&draft.bcc),
        clean(&draft.subject),
        clean(&draft.body),
        clean(&draft.history_label),
        clean(&draft.history_text),
        attachments,
        clean(&draft.body_html),
    ];
    store.set_setting(&key(message_id_header), &fields.join(&FIELD.to_string()))
}

pub(crate) fn forget(store: &Store, message_id_header: &str) {
    let _ = store.delete_setting(&key(message_id_header));
}

/// Der Entwurf, wie er auf diesem Gerät gespeichert wurde. `None`, wenn er woanders entstanden ist.
pub(crate) fn recall(store: &Store, message_id_header: &str, account_id: i64) -> Option<Draft> {
    let raw = store.setting(&key(message_id_header))?;
    let f: Vec<&str> = raw.split(FIELD).collect();
    if f.len() != 10 && f.len() != 11 {
        return None;
    }
    let kind = match f[0] {
        "new" => DraftKind::New,
        "reply" => DraftKind::Reply,
        "reply-all" => DraftKind::ReplyAll,
        "forward" => DraftKind::Forward,
        "edit" => DraftKind::Edit,
        _ => return None,
    };
    let double = format!("{ITEM}{ITEM}");
    let attachments = if f[9].is_empty() {
        vec![]
    } else {
        f[9].split(double.as_str())
            .filter_map(|a| {
                let p: Vec<&str> = a.split(ITEM).collect();
                (p.len() == 4).then(|| DraftAttachment {
                    name: p[0].to_string(),
                    path: p[1].to_string(),
                    original_index: p[2].parse().unwrap_or(-1),
                    size_label: p[3].to_string(),
                })
            })
            .collect()
    };
    Some(Draft {
        account_id,
        kind,
        original_id: f[1].parse().ok()?,
        to: f[2].to_string(),
        cc: f[3].to_string(),
        bcc: f[4].to_string(),
        subject: f[5].to_string(),
        body: f[6].to_string(),
        attachments,
        history_label: f[7].to_string(),
        history_text: f[8].to_string(),
        draft_id: 0,
        body_html: f.get(10).map(|h| h.to_string()).unwrap_or_default(),
    })
}
