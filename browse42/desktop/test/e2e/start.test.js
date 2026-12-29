'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { site, launch, until } = require('./helpers');

test('Sitzung kommt nach dem Neustart zurück, Tabs laden erst beim Anklicken', async () => {
  const s = await site(); let b = await launch();
  await b.main((x, u) => { x.current().go(u + '/eins'); x.current().addTab({ url: u + '/zwei' }); }, s.url);
  await until(() => b.main((x) => x.current().tabs.map((t) => t.title).join() === 'Seite /eins,Seite /zwei')); await b.app.close();
  s.hits.length = 0; b = await launch({ dir: b.dir });
  assert.deepEqual(await b.main((x) => x.current().tabs.map((t) => t.title)), ['Seite /eins', 'Seite /zwei']);
  await until(() => s.hits.includes('/zwei')); assert.ok(!s.hits.includes('/eins'));
  await b.shell.locator('.tab').first().click(); await until(() => s.hits.includes('/eins')); await b.app.close(); s.close();
});
test('Ein Fehler beim Beenden hält den Browser nicht auf', async () => {
  const b = await launch(); await b.main((x) => { const close = x.store.close.bind(x.store); x.store.close = () => { close(); setImmediate(() => { throw new Error('Absicht'); }); }; });
  const t = Date.now(); await b.app.close(); assert.ok(Date.now() - t < 9000);
});
test('Alle eigenen Seiten laden ohne Fehler, Einstellungen wirken', async () => {
  const b = await launch(); const errors = [];
  b.app.context().on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); }); b.app.context().on('weberror', (e) => errors.push(String(e.error())));
  for (const [p, t] of [['verlauf', 'Verlauf'], ['lesezeichen', 'Lesezeichen'], ['downloads', 'Downloads'], ['passwoerter', 'Passwörter'], ['geraete', 'Geräte'], ['einstellungen', 'Einstellungen']]) {
    await b.main((x, y) => x.current().openInternal(y), p); const page = await b.page('browse42://' + p); await page.waitForSelector(`h1:text("${t}")`);
  }
  const e = await b.page('browse42://einstellungen'); await e.click('text=Dunkel'); await until(() => b.main((x) => x.isDark())); await until(() => e.evaluate(() => document.documentElement.classList.contains('dark')));
  await b.main((x) => x.current().newTab()); const p = await b.page('browse42://start'); await p.click('text=Anpassen'); await p.click('text=Neu >> nth=-1'); await p.locator('dialog input').nth(0).fill('Test'); await p.locator('dialog input').nth(1).fill('heise.de'); await p.click('dialog >> text=Sichern'); await p.waitForSelector('.tile:has-text("Test")');
  assert.deepEqual(errors, []); await b.app.close();
});
