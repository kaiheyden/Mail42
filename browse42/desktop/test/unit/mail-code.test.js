'use strict';
const test = require('node:test'), assert = require('node:assert');
const { pick, codeIn, belongs, textOf } = require('../../src/main/mail-code');
const now = Date.now(), mail = (from, subject, body, head = '') => ({ at: now - 60e3, raw: Buffer.from(`From: Dienst <x@${from}>\r\nSubject: ${subject}\r\n${head}\r\n${body}`).toString('latin1') });
test('Codes finden, anderes nicht', () => {
  for (const [t, c] of [['Dein Code lautet 482913. Er gilt bis 2026.', '482913'], ['Ihr Bestätigungscode: 123 456', '123456'], ['G-771204 is your Google verification code', '771204'], ['Use code AB3K9Z to sign in', 'AB3K9Z'], ['Rechnung 4711889 über 1234,50 € vom 12.03.2026', ''], ['PIN 4821', '4821'], ['Anmeldung am 24.12.2026 um 18:30, Kundennummer steht unten. Code: 900100', '900100'], ['https://x.example/code/123456', '']]) assert.equal(codeIn(t), c, t);
});
test('Nur Codes vom passenden Absender', () => {
  const m = [mail('mail.bank.example', 'Hallo', 'Ihr Code: 482913')];
  assert.deepEqual(pick(m, 'https://www.bank.example/login', now), { code: '482913', from: 'mail.bank.example' });
  assert.equal(pick(m, 'https://bank-example.test/login', now).code, undefined); assert.equal(pick(m, 'https://bank-example.test/', now).other, 'mail.bank.example');
  assert.equal(pick([{ ...m[0], at: now - 16 * 60e3 }], 'https://bank.example/', now), null);
  assert.ok(belongs('accountprotection.microsoft.com', 'https://login.live.com/')); assert.ok(!belongs('a.github.io', 'https://b.github.io/')); assert.ok(!belongs('com', 'https://x.com/'));
});
test('Mails entschlüsseln: quoted-printable, base64, HTML, kodierter Betreff', () => {
  const html = '<style>.a{width:600000px}</style><p>Dein Best&auml;tigungscode</p><b>55 12 90</b><p>Code</p><b>551290</b>';
  const raw = `--g\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\nBest=C3=A4tigungscode: 77=\r\n8899\r\n--g\r\nContent-Type: text/html\r\nContent-Transfer-Encoding: base64\r\n\r\n${Buffer.from(html).toString('base64')}\r\n--g--`;
  const m = mail('shop.example', '=?utf-8?B?' + Buffer.from('Grüße').toString('base64') + '?=', raw, 'Content-Type: multipart/alternative; boundary="g"\r\n');
  assert.match(textOf(m.raw), /Bestätigungscode: 778899/); assert.equal(pick([m], 'https://shop.example/', now).code, '778899');
  const h = mail('shop.example', 'x', Buffer.from(html).toString('base64'), 'Content-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n'); assert.equal(pick([h], 'https://shop.example/', now).code, '551290');
});
