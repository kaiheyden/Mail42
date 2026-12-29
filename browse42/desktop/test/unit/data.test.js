'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), os = require('node:os'), path = require('node:path');
const { parsePasswordCsv } = require('../../src/main/csv');
const { parseBookmarksHtml, parseChromeBookmarks } = require('../../src/main/bookmarks-import');
const { Store } = require('../../src/main/store');
const { Passwords, generatePassword } = require('../../src/main/passwords');

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'b42u-'));
let n = 0;
const store = () => new Store(path.join(dir, `${n++}.db`));
const safe = { isEncryptionAvailable: () => true, encryptString: (s) => Buffer.from(s).map((b) => b ^ 90), decryptString: (b) => Buffer.from(b.map((x) => x ^ 90)).toString() };

test('Google-Passwortdatei: Kommas, Anführungszeichen, Zeilenumbrüche, App-Einträge', () => {
  const r = parsePasswordCsv('\uFEFFname,url,username,password,note\r\nheise,https://www.heise.de/sso/login,kai,"a,b""c",\r\nApp,android://abc@com.x/,kai,x,\r\nzwei,https://b.de/,,ä ö,"eins\nzwei"\r\n');
  assert.equal(r.skipped, 1);
  assert.deepEqual(r.entries, [{ origin: 'https://www.heise.de', username: 'kai', password: 'a,b"c', note: '' }, { origin: 'https://b.de', username: '', password: 'ä ö', note: 'eins\nzwei' }]);
  assert.equal(parsePasswordCsv('a,b\n1,2').valid, false);
});
test('Lesezeichen aus HTML und Chrome', () => {
  assert.deepEqual(parseBookmarksHtml('<DL><p><DT><A HREF="https://a.de/?x=1&amp;y=2" ADD_DATE="1">A &amp; B</A><DT><H3 X>Arbeit</H3><DL><p><DT><A HREF="https://b.de/">B</A><DT><A HREF="javascript:x">J</A></DL><p><DT><A HREF="https://c.de/">C</A></DL>'),
    [{ url: 'https://a.de/?x=1&y=2', title: 'A & B', folder: '' }, { url: 'https://b.de/', title: 'B', folder: 'Arbeit' }, { url: 'https://c.de/', title: 'C', folder: '' }]);
  const c = parseChromeBookmarks(JSON.stringify({ roots: { bookmark_bar: { name: 'Bar', children: [{ type: 'url', url: 'https://a.de/', name: 'A' }, { type: 'folder', name: 'F', children: [{ type: 'url', url: 'https://b.de/', name: 'B' }] }] }, other: { name: 'Weitere', children: [{ type: 'url', url: 'https://c.de/', name: 'C' }] } } }));
  assert.deepEqual(c.map((b) => b.folder), ['', 'F', 'Weitere']);
});
test('Verlauf: suchen, löschen, Rangfolge', () => {
  const s = store(), old = Date.now() - 5 * 36e5;
  s.addVisit('https://heise.de/', 'heise online', true); s.addVisit('https://heise.de/', '', true);
  s.addVisit('https://x.de/100%25', '100% Rabatt', false, old); s.addVisit('https://x.de/heise', 'Artikel über heise', false);
  assert.equal(s.searchPages('hei')[0].url, 'https://heise.de/');
  assert.equal(s.searchPages('hei')[0].title, 'heise online');
  assert.equal(s.history('100%').length, 1);
  assert.equal(s.history('%').length, 1, 'Prozent ist kein Platzhalter');
  s.clearHistory(Date.now() - 36e5);
  assert.deepEqual(s.history().map((r) => r.url), ['https://x.de/100%25']);
  s.deleteVisit(s.history()[0].id); assert.equal(s.searchPages('rabatt').length, 0);
});
test('Lesezeichen verschieben und nicht doppelt importieren', () => {
  const s = store(), ids = ['a', 'b', 'c'].map((t) => s.addBookmark({ url: `https://${t}.de/`, title: t }));
  s.moveBookmark(ids[2], ids[0]); assert.deepEqual(s.bookmarks().map((b) => b.title), ['c', 'a', 'b']);
  assert.equal(s.importBookmarks([{ url: 'https://a.de/', title: 'A' }, { url: 'https://d.de/', title: 'D' }]), 1);
});
test('Passwörter: verschlüsselt, nur für die richtige Seite', () => {
  const s = store(), p = new Passwords(s, safe);
  p.save({ origin: 'https://www.bank.de', username: 'kai', password: 'streng-geheim' });
  p.save({ origin: 'https://eins.github.io', username: 'kai', password: 'x' });
  p.save({ origin: 'http://192.168.1.1', username: 'admin', password: 'r' });
  assert.equal(p.matches('https://bank.de/login').length, 1);
  assert.equal(p.matches('https://login.bank.de/')[0].other, true);
  assert.equal(p.matches('http://bank.de/').length, 0, 'nie von https auf http');
  assert.equal(p.matches('https://bank.de.evil.com/').length, 0);
  assert.equal(p.matches('https://zwei.github.io/').length, 0);
  assert.equal(p.matches('http://192.168.1.2/').length, 0); assert.equal(p.matches('http://192.168.1.1/x').length, 1);
  assert.equal(p.compare('https://bank.de/', 'kai', 'streng-geheim').action, 'none');
  assert.equal(p.compare('https://bank.de/', 'kai', 'neu').action, 'update');
  assert.equal(p.compare('https://bank.de/', 'eva', 'neu').action, 'add');
  s.db.exec('PRAGMA wal_checkpoint(TRUNCATE)');
  assert.ok(!fs.readFileSync(path.join(dir, `${n - 1}.db`)).includes('streng-geheim'));
  assert.match(generatePassword(), /^\w{6}-\w{6}-\w{6}$/);
});
