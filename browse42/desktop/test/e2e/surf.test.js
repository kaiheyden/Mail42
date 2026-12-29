'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { site, launch, until } = require('./helpers');
let s, b;
test.before(async () => { s = await site(); b = await launch(); });
test.after(async () => { await b.app.close(); s.close(); });
const tabs = () => b.main((x) => x.current().tabs.map((t) => ({ id: t.id, url: t.url, title: t.title, on: t === x.current().active })));
// Kurz warten, bis der Fokus wirklich in der Adresszeile liegt: Der Test tippt sonst schneller als jeder Mensch.
const go = async (url) => { await new Promise((r) => setTimeout(r, 200)); await b.shell.focus('#address'); await b.shell.waitForSelector('#pill.edit'); await b.shell.fill('#address', url); await b.shell.press('#address', 'Enter'); };
const titled = (t) => until(async () => (await tabs()).find((x) => x.title === t));

test('Adresse eingeben, zurück, vor, Verlauf', async () => {
  await go(s.url + '/eins'); await titled('Seite /eins');
  const p = await b.page('/eins'); await p.click('#zwei'); await titled('Seite /zwei');
  await b.shell.click('#back'); await titled('Seite /eins');
  await b.shell.click('#forward'); await titled('Seite /zwei');
  assert.deepEqual([...new Set(await b.main((x) => x.store.history().map((h) => h.title)))].sort(), ['Seite /eins', 'Seite /zwei']);
});
test('Links in neuem Tab und Popups mit Rückkanal (für „Mit Google anmelden“)', async () => {
  await go(s.url + '/fenster'); await titled('Fenster');
  const p = await b.page('/fenster');
  await p.click('#neu'); await until(async () => (await tabs()).find((t) => t.title === 'Seite /zwei' && t.on));
  await b.main((x) => x.current().select(x.current().tabs.find((t) => t.title === 'Fenster')));
  await p.click('#auf'); await titled('Popup'); await titled('Gruss');
});
test('Tab schließen und wieder öffnen, mit Rückweg', async () => {
  await go(s.url + '/a'); await titled('Seite /a'); await go(s.url + '/b'); await titled('Seite /b');
  const n = (await tabs()).length;
  await b.main((x) => x.current().closeTab(x.current().active)); await until(async () => (await tabs()).length === n - 1);
  await b.main((x) => x.current().reopen()); await titled('Seite /b');
  await until(() => b.shell.isEnabled('#back')); await b.shell.click('#back'); await titled('Seite /a');
});
test('Fehlerseite mit „Nochmal versuchen“ behält die Adresse', async () => {
  await go('http://127.0.0.1:9/weg'); const t = await titled('127.0.0.1');
  assert.equal(t.url, 'http://127.0.0.1:9/weg');
  const text = await until(() => b.main((x) => x.current().active.wc.executeJavaScript('document.body.innerText').then((v) => (v.includes('Nochmal') ? v : ''))));
  assert.match(text, /Seite nicht erreichbar/);
});
test('Cookie-Banner werden abgelehnt, nie angenommen', async () => {
  await go(s.url + '/kekse-bekannt'); await titled('Abgelehnt'); assert.equal(await until(() => b.main((x) => x.current().active.banner)), 'abgelehnt');
  await go(s.url + '/kekse'); await titled('Alle ablehnen');
  await go(s.url + '/kekse-nur-ja'); await titled('Nur ja'); await new Promise((r) => setTimeout(r, 4000)); assert.equal((await tabs()).find((t) => t.on).title, 'Nur ja');
  await b.main((x) => x.store.set('cookieBanner', false)); await go(s.url + '/kekse'); await titled('Kekse'); await new Promise((r) => setTimeout(r, 2500)); assert.equal((await tabs()).find((t) => t.on).title, 'Kekse');
  await b.main((x) => x.store.set('cookieBanner', true));
});
test('Webseiten kommen nicht an die Seiten des Browsers', async () => {
  await go(s.url + '/boese'); await titled('Boese'); const p = await b.page('/boese');
  await p.evaluate(() => document.getElementById('a').click()); await new Promise((r) => setTimeout(r, 500));
  assert.equal((await tabs()).find((t) => t.on).url, s.url + '/boese');
  assert.equal(await p.evaluate(() => typeof window.b42 + typeof window.ui + typeof window.require), 'undefinedundefinedundefined');
  assert.ok(!p.frames().some((f) => f !== p.mainFrame() && f.url() === 'browse42://passwoerter/' ), 'keine eigene Seite im Rahmen');
  assert.ok(!/Electron|browse42/i.test(await p.evaluate(() => navigator.userAgent)));
});
test('Suche in der Seite und Zoom', async () => {
  await go(s.url + '/suche'); await titled('Seite /suche');
  await b.main((x) => x.current().openFind());
  const f = b.overlay('find'); await f.fill('input', 'Wort'); await until(async () => /von 3/.test(await f.textContent('.find span')));
  await b.main((x) => { x.current().closeFind(); x.current().active.zoom(1); });
  await until(async () => (await b.shell.textContent('#zoom')) === '110 %'); await b.shell.click('#zoom'); await until(() => b.shell.isHidden('#zoom'));
});
test('Vorschläge ergänzen besuchte Seiten', async () => {
  await b.main((x) => { x.store.set('suggest', false); x.store.addVisit('https://www.heise.de/', 'heise online', true); });
  await b.shell.focus('#address'); await b.shell.fill('#address', ''); await b.shell.locator('#address').pressSequentially('hei', { delay: 60 });
  await until(async () => (await b.shell.inputValue('#address')) === 'heise.de');
  await until(async () => (await b.overlay('suggest').locator('.sug').first().textContent()).startsWith('heise.de'));
  await b.shell.press('#address', 'Backspace'); assert.equal(await b.shell.inputValue('#address'), 'hei');
  await b.shell.press('#address', 'Escape'); await b.shell.press('#address', 'Escape');
});
test('Lesezeichen über den Stern', async () => {
  await go(s.url + '/merken'); await titled('Seite /merken'); await b.shell.click('#star');
  const o = b.overlay('popover'); await o.waitForSelector('#t'); await o.fill('#t', 'Mein Link'); await o.click('text=Fertig');
  await until(async () => (await b.shell.textContent('#marks'))?.includes('Mein Link'));
});
