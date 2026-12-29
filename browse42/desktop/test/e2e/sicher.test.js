'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path');
const { site, launch, until } = require('./helpers');
let s, b;
test.before(async () => { s = await site(); b = await launch(); });
test.after(async () => { await b.app.close(); s.close(); });
const go = async (url) => { await b.main((x, u) => x.current().go(u), url); return b.page(new URL(url).pathname); };
const title = (t) => until(() => b.main((x, y) => x.current().active.title === y, t));
const pop = () => b.overlay('popover');

test('Passwort merken und wieder einsetzen, erst nach Klick', async () => {
  let p = await go(s.url + '/login'); await p.fill('[name=username]', 'kai'); await p.fill('[name=password]', 'geheim'); await p.click('button');
  await title('Drin'); await pop().click('button:text-is("Merken")');
  await until(() => b.main((x) => x.passwords.list().length === 1));
  p = await go(s.url + '/login'); await p.waitForSelector('[name=password]');
  assert.equal(await p.inputValue('[name=password]'), '');
  await until(async () => { await p.click('[name=username]'); return pop().locator('.pw .item').first().isVisible(); });
  await pop().locator('.pw .item').first().click();
  await until(async () => (await p.inputValue('[name=password]')) === 'geheim'); assert.equal(await p.inputValue('[name=username]'), 'kai');
});
test('Touch ID vor dem Einsetzen: ohne Bestätigung bleibt das Feld leer', async () => {
  const r = await b.main(async (x) => {
    const old = x.unlock, sent = [], tab = x.current().active, ask = tab.win.ask;
    await tab.wc.executeJavaScript("document.querySelector('[name=password]').value = ''");
    const [e] = x.passwords.list(); tab.win.ask = async () => ({ id: e.id }); const seen = [];
    for (const ok of [false, true]) { x.unlock = async (why) => { seen.push(why); return ok; }; const p = x.passwordFlow.offer(tab, tab.wc.getURL(), { rect: { x: 1, y: 1, width: 9, height: 9 } }); await p; await new Promise((q) => setTimeout(q, 200)); sent.push(await tab.wc.executeJavaScript("[...document.querySelectorAll('input[type=password]')].map((i) => i.value).join()")); }
    x.unlock = old; tab.win.ask = ask; return { sent, seen, host: e.host };
  });
  assert.equal(r.seen.length, 2); assert.deepEqual(r.sent, ['', 'geheim']); assert.ok(r.seen[0].includes(r.host));
});
test('Anmeldefenster des Servers', async () => {
  await b.main((x, u) => x.current().go(u), s.url + '/geheim');
  await pop().fill('#u', 'kai'); await pop().fill('#p', 'pw'); await pop().press('#p', 'Enter'); await title('Offen kai:pw');
});
test('Berechtigung: Frage, Antwort gemerkt', async () => {
  const p = await go(s.url + '/standort'); await p.click('#go'); await pop().click('text=Erlauben'); await title('granted');
  assert.equal(await b.main((x) => x.store.permissions().length), 1);
});
test('Download landet im Ordner und in der Liste', async () => {
  const dir = path.join(b.dir, 'dl'); await b.main((x, d) => x.store.set('downloadDir', d), dir);
  for (let i = 0; i < 2; i++) await b.main((x, u) => x.current().active.wc.downloadURL(u), s.url + '/datei.bin');
  await until(() => fs.existsSync(path.join(dir, 'Bericht.bin')) && fs.existsSync(path.join(dir, 'Bericht (1).bin')));
  await until(() => b.main((x) => x.store.downloads().filter((d) => d.state === 'done' && d.size === 50000).length === 2));
});
test('Privates Fenster hinterlässt nichts', async () => {
  const before = await b.main((x) => x.store.history().length);
  await b.main((x, u) => { x.openWindow({ isPrivate: true, urls: [u] }); }, s.url + '/heimlich');
  const p = await b.page('/heimlich'); await p.evaluate(() => { document.cookie = 'a=1'; localStorage.x = 1; });
  assert.equal(await b.main((x) => x.store.history().length), before);
  await b.main((x) => x.current().win.close()); await until(() => b.main((x) => x.windows.length === 1));
  await b.main((x, u) => { x.openWindow({ isPrivate: true, urls: [u] }); }, s.url + '/heimlich');
  const q = await until(() => b.app.windows().find((w) => w !== p && w.url().includes('/heimlich'))); assert.equal(await q.evaluate(() => document.cookie + (localStorage.x || '')), '');
  await b.main((x) => x.current().win.close()); await until(() => b.main((x) => x.windows.length === 1));
  assert.ok(!JSON.stringify(await b.main((x) => { x.saveSession(); return x.store.raw('session'); })).includes('heimlich'));
});
test('Werbeblocker: blockiert, und lässt sich je Seite ausschalten', async () => {
  await b.main((x) => x.adblock.useRules('/ads/banner.js$image\n127.0.0.1###zwei'));
  let n = s.hits.filter((h) => h.startsWith('/ads')).length; await go(s.url + '/werbung'); await title('Seite /werbung');
  await until(() => b.main((x) => x.current().active.blocked === 1)); assert.equal(s.hits.filter((h) => h.startsWith('/ads')).length, n);
  await until(async () => (await b.page('/werbung')).evaluate(() => getComputedStyle(document.getElementById('zwei')).display === 'none'));
  await b.shell.click('#site'); await pop().click('.switch');
  await until(() => s.hits.filter((h) => h.startsWith('/ads')).length > n);
});
