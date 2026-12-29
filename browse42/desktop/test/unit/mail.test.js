'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { imapServer } = require('../imap-server');
const { Imap } = require('../../src/main/imap');
const { putDraft, draftsFolder, word } = require('../../src/main/mail');

test('Entwurf mit PDF landet im richtigen Ordner und ist nicht verschickt', async () => {
  const srv = await imapServer(), conf = { host: '127.0.0.1', port: srv.port, user: srv.user };
  const sync = { conf, secret: () => ({ pass: srv.pass }), client: (c, pass) => new Imap({ ...c, pass, tlsOptions: { rejectUnauthorized: false } }) };
  const pdf = Buffer.from('%PDF-1.7 ' + 'x'.repeat(5000)), title = 'Grüße: „Ein sehr langer Titel“, der über mehrere Zeilen im Kopf geht 👋 und weiter';
  await putDraft(sync, { title, url: 'https://example.org/ü', pdf });
  const [m] = srv.box.get('Entw&APw-rfe').items, raw = m.raw.toString('latin1'); assert.equal(m.flags, '\\Draft \\Seen');
  const subject = /Subject: (.*(?:\r\n .*)*)/.exec(raw)[1].split('\r\n ').map((w) => Buffer.from(/\?B\?(.*)\?=/.exec(w)[1], 'base64').toString()).join(''); assert.equal(subject, title);
  const mark = /boundary="([^"]+)"/.exec(raw)[1], parts = raw.split('--' + mark); assert.equal(parts.length, 4); assert.equal(parts[3], '--\r\n');
  assert.deepEqual(Buffer.from(parts[2].split('\r\n\r\n')[1], 'base64'), pdf); assert.match(Buffer.from(parts[1].split('\r\n\r\n')[1], 'base64').toString(), /https:\/\/example\.org\/ü/); assert.ok(raw.split('\r\n').every((l) => l.length < 400));
  await assert.rejects(putDraft({ ...sync, secret: () => ({ pass: 'falsch' }) }, { title, url: 'https://x.de' }), /Passwort/); srv.close();
});
test('Ordner für Entwürfe', () => {
  const l = (...x) => x.map((t) => [t]);
  assert.equal(draftsFolder(l('* LIST (\\HasNoChildren) "." INBOX', '* LIST () "." INBOX.Drafts')), 'INBOX.Drafts');
  assert.equal(draftsFolder(l('* LIST () "/" Drafts', '* LIST (\\Drafts) "/" "[Gmail]/Entw&APw-rfe"')), '[Gmail]/Entw&APw-rfe');
  assert.equal(draftsFolder(l('* LIST () "/" Archiv')), null); assert.equal(word('a\r\nBcc: x@y.z'), 'a Bcc: x@y.z');
});
