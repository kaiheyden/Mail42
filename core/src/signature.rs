//! Signaturen: pro Konto, aus ein paar Antworten nach einer festen Vorlage gebaut (ohne KI).

use crate::model::SignatureAnswers;
use crate::store::Store;

const SEP: char = '\u{1f}';

fn text_key(account_id: i64) -> String {
    format!("signature:{account_id}")
}

fn answers_key(account_id: i64) -> String {
    format!("signature_answers:{account_id}")
}

/// Signatur des Kontos; ohne eigene gilt die allgemeine aus den Einstellungen.
pub(crate) fn for_account(store: &Store, account_id: i64, fallback: &str) -> String {
    store
        .setting(&text_key(account_id))
        .unwrap_or_else(|| fallback.to_string())
}

pub(crate) fn saved_text(store: &Store, account_id: i64) -> Option<String> {
    store.setting(&text_key(account_id))
}

pub(crate) fn saved_answers(store: &Store, account_id: i64) -> Option<SignatureAnswers> {
    let raw = store.setting(&answers_key(account_id))?;
    let mut parts = raw.split(SEP).map(str::to_string);
    let mut next = || parts.next().unwrap_or_default();
    Some(SignatureAnswers {
        greeting: next(),
        name: next(),
        role: next(),
        company: next(),
        address: next(),
        phone: next(),
        mobile: next(),
        email: next(),
        website: next(),
        legal: next(),
    })
}

pub(crate) fn save(
    store: &Store,
    account_id: i64,
    answers: &SignatureAnswers,
    text: &str,
) -> crate::error::Result<()> {
    let clean = |s: &str| s.replace(SEP, " ");
    let fields = [
        &answers.greeting,
        &answers.name,
        &answers.role,
        &answers.company,
        &answers.address,
        &answers.phone,
        &answers.mobile,
        &answers.email,
        &answers.website,
        &answers.legal,
    ];
    let raw = fields
        .iter()
        .map(|f| clean(f))
        .collect::<Vec<_>>()
        .join(&SEP.to_string());
    store.set_setting(&answers_key(account_id), &raw)?;
    store.set_setting(&text_key(account_id), text.trim_end())
}

fn one_line(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Die fertige Signatur aus den Antworten. Leere Angaben fallen einfach weg.
pub(crate) fn build(a: &SignatureAnswers) -> String {
    let greeting = one_line(&a.greeting);
    let name = one_line(&a.name);
    let role = one_line(&a.role);
    let company = one_line(&a.company);
    let address = one_line(&a.address);
    let phone = one_line(&a.phone);
    let mobile = one_line(&a.mobile);
    let email = one_line(&a.email);
    let website = one_line(&a.website)
        .trim_start_matches("https://")
        .trim_start_matches("http://")
        .trim_end_matches('/')
        .to_string();

    let mut blocks: Vec<String> = vec![];
    if !greeting.is_empty() {
        blocks.push(greeting);
    }

    let person: Vec<String> = [name, role].into_iter().filter(|s| !s.is_empty()).collect();
    if !person.is_empty() {
        blocks.push(person.join("\n"));
    }

    let mut contact: Vec<String> = [company, address]
        .into_iter()
        .filter(|s| !s.is_empty())
        .collect();
    let mut numbers = vec![];
    if !phone.is_empty() {
        numbers.push(format!("Tel. {phone}"));
    }
    if !mobile.is_empty() {
        numbers.push(format!("Mobil {mobile}"));
    }
    if !numbers.is_empty() {
        contact.push(numbers.join(" · "));
    }
    let web: Vec<String> = [email, website]
        .into_iter()
        .filter(|s| !s.is_empty())
        .collect();
    if !web.is_empty() {
        contact.push(web.join(" · "));
    }
    if !contact.is_empty() {
        blocks.push(contact.join("\n"));
    }

    // Pflichtangaben: Zeilen bleiben, wie sie eingegeben wurden.
    let legal: Vec<String> = a
        .legal
        .lines()
        .map(one_line)
        .filter(|l| !l.is_empty())
        .collect();
    if !legal.is_empty() {
        blocks.push(legal.join("\n"));
    }
    blocks.join("\n\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answers() -> SignatureAnswers {
        SignatureAnswers {
            greeting: "Mit freundlichen Grüßen".into(),
            name: "Kai  Muster".into(),
            role: "Geschäftsführer".into(),
            company: "Muster Sicherheitstechnik GmbH".into(),
            address: "Musterstraße 1, 12345 Musterstadt".into(),
            phone: "069 123456".into(),
            mobile: String::new(),
            email: "kai@muster.example".into(),
            website: "https://www.muster.example/".into(),
            legal: "Geschäftsführer: Kai Muster\nAmtsgericht Musterstadt, HRB 1234".into(),
        }
    }

    #[test]
    fn signature_is_built_from_answers() {
        assert_eq!(
            build(&answers()),
            "Mit freundlichen Grüßen\n\nKai Muster\nGeschäftsführer\n\n\
Muster Sicherheitstechnik GmbH\nMusterstraße 1, 12345 Musterstadt\nTel. 069 123456\n\
kai@muster.example · www.muster.example\n\n\
Geschäftsführer: Kai Muster\nAmtsgericht Musterstadt, HRB 1234"
        );
    }

    #[test]
    fn empty_answers_leave_no_gaps() {
        let a = SignatureAnswers {
            greeting: "Viele Grüße".into(),
            name: "Kai".into(),
            role: String::new(),
            company: String::new(),
            address: String::new(),
            phone: String::new(),
            mobile: "0171 1234567".into(),
            email: String::new(),
            website: String::new(),
            legal: String::new(),
        };
        assert_eq!(build(&a), "Viele Grüße\n\nKai\n\nMobil 0171 1234567");
    }
}
