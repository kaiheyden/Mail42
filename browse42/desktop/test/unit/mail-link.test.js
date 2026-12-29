'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { parse, guess } = require('../../src/main/mail-link');
const link = (url, account) => `browse42-mail://open?account=${encodeURIComponent(account)}&url=${encodeURIComponent(url)}`;

test('Link aus Mail42 wird sauber gelesen', () => {
  assert.deepEqual(parse(link('https://example.com/a?b=1&c=ä#d', 'Kai@Klug.example')), { url: 'https://example.com/a?b=1&c=%C3%A4#d', account: 'kai@klug.example' });
  assert.equal(parse(link('https://example.com/', 'kein konto')).account, '');
});
test('Nur Webseiten, nichts anderes', () => {
  for (const u of ['javascript:alert(1)', 'file:///etc/passwd', 'browse42://passwoerter/', 'data:text/html,x', '', 'browse42-mail://open?url=https://a.example']) assert.equal(parse(link(u, 'a@b.example')), null, u);
  assert.equal(parse('https://example.com/'), null);
});
test('Vorschlag für den Bereich', () => { assert.equal(guess('a@sicherheit-klug.example'), 'klug'); assert.equal(guess('klug@web.example'), 'privat'); assert.equal(guess(''), 'privat'); });
