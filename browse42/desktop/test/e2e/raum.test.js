'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { site, launch, until } = require('./helpers');
let s, b;
test.before(async () => { s = await site(); b = await launch(); });
test.after(async () => { await b.app.close(); s.close(); });
const titles = () => b.main((x) => x.current().tabs.map((t) => t.title).join());
const shot = async (n) => { if (!process.env.FOTOS) return; await new Promise((r) => setTimeout(r, 500)); await b.shell.screenshot({ path: `${process.env.FOTOS}/${n}.png` }); };

test('Zwei Seiten nebeneinander: Plätze, Wechsel, Breite, Schließen', async () => {
  await b.main((x, u) => { const w = x.current(); w.active.load(u + '/eins'); w.beside(w.active, u + '/zwei'); }, s.url); await until(async () => (await titles()) === 'Seite /eins,Seite /zwei');
  const see = () => b.main((x) => { const w = x.current(); return w.tabs.map((t) => ({ on: t === w.active, seen: t.view.getVisible(), ...t.view.getBounds() })); });
  let [l, r] = await see(); assert.ok(l.seen && r.seen && r.on); assert.equal(r.x, l.x + l.width + 8); assert.ok(Math.abs(l.width - r.width) <= 1); await shot('zwei');
  await b.shell.locator('.tab').first().click(); await until(async () => (await see())[0].on); assert.ok((await see()).every((t) => t.seen)); await until(async () => (await b.shell.inputValue('#address')).includes('/eins'));
  await b.main((x) => x.current().tabs[1].wc.focus()); await until(async () => (await see())[1].on);
  const box = await b.shell.locator('#split').boundingBox(); await b.shell.mouse.move(box.x + 4, box.y + 200); await b.shell.mouse.down(); await b.shell.mouse.move(box.x - 200, box.y + 200, { steps: 4 }); await b.shell.mouse.up();
  await until(async () => { [l, r] = await see(); return r.width - l.width > 300; }).catch(async () => { throw new Error('Breite bleibt: ' + JSON.stringify({ box, l, r, jetzt: await b.shell.locator('#split').boundingBox(), fenster: await b.shell.evaluate(() => [innerWidth, innerHeight, devicePixelRatio]) })); });
  await b.main((x) => { x.current().addTab({}); }); assert.deepEqual((await see()).map((t) => t.seen), [false, false, true]); await b.main((x) => x.current().select(x.current().tabs[0])); assert.deepEqual((await see()).map((t) => t.seen), [true, true, false]);
  await b.main((x) => x.current().closeTab(x.current().tabs[0])); await until(async () => (await see()).length === 2); [l] = await see(); assert.ok(l.on && l.seen && l.width > 700);
});
test('Arbeitsbereiche: eigene Tabs, eigene Anmeldungen, überleben den Neustart', async () => {
  const cookies = () => b.main(async (x, u) => (await x.current().session.cookies.get({ url: u })).map((c) => c.value).join(), s.url);
  await b.main(async (x, u) => { await x.current().session.cookies.set({ url: u, name: 'wer', value: 'kai', expirationDate: Date.now() / 1000 + 9999 }); }, s.url); const before = await titles();
  await b.main((x, u) => x.current().switchSpace('klug', u + '/arbeit'), s.url); await until(async () => (await titles()) === 'Seite /arbeit'); assert.equal(await cookies(), ''); await until(async () => (await b.shell.innerText('#space')) === 'Klug'); await shot('klug');
  await b.main((x, u) => x.current().session.cookies.set({ url: u, name: 'wer', value: 'klug', expirationDate: Date.now() / 1000 + 9999 }), s.url);
  await b.main((x) => x.current().switchSpace('privat')); assert.equal(await titles(), before); assert.equal(await cookies(), 'kai');
  await b.main((x) => { const w = x.current(); w.join(w.tabs[0], w.tabs[1]); w.switchSpace('klug'); }); await b.app.close(); b = await launch({ dir: b.dir });
  assert.equal(await titles(), 'Seite /arbeit'); assert.equal(await cookies(), 'klug'); await b.main((x) => x.current().switchSpace('privat')); assert.equal((await titles()).split(',').length, 2); assert.equal(await cookies(), 'kai'); assert.ok(await b.main((x) => x.current().active.mate?.view.getVisible()));
  // Letzter Tab eines Bereichs zu: das Fenster bleibt mit dem anderen offen.
  await b.main((x) => { const w = x.current(); w.switchSpace('klug'); w.closeTab(w.active); }); await until(() => b.main((x) => x.current().space === 'privat' && !x.current().parked.klug));
});
test('Links aus Mail42 öffnen im Bereich des Kontos, auch nach einer Änderung', async () => {
  const link = (p, a) => `browse42-mail://open?account=${encodeURIComponent(a)}&url=${encodeURIComponent(s.url + p)}`;
  const go = (l) => b.main((x, y) => x.openLinks([y]), l), now = () => b.main((x) => x.current().space);
  await go(link('/rechnung', 'kai@klug.example')); await until(async () => (await titles()).includes('Seite /rechnung')); assert.equal(await now(), 'klug');
  await go(link('/urlaub', 'kai@post.example')); await until(async () => (await titles()).includes('Seite /urlaub')); assert.equal(await now(), 'privat');
  await b.main((x) => { x.current().active.load('browse42://einstellungen/'); }); const page = await until(() => b.app.windows().find((w) => w.url() === 'browse42://einstellungen/'));
  await page.getByText('kai@post.example').waitFor(); await page.locator('.group > div', { hasText: 'kai@post.example' }).getByText('Klug', { exact: true }).click();
  await until(() => b.main((x) => x.store.get('mailSpaces')['kai@post.example'] === 'klug'));
  if (process.env.FOTOS) { await page.getByText('Links aus Mail42').scrollIntoViewIfNeeded(); await page.screenshot({ path: `${process.env.FOTOS}/mail-links.png` }); }
  await go(link('/urlaub2', 'kai@post.example')); await until(async () => (await titles()).includes('Seite /urlaub2')); assert.equal(await now(), 'klug');
  const n = await b.main((x) => x.current().allTabs().length); await go('browse42-mail://open?account=a@b.example&url=file%3A%2F%2F%2Fetc%2Fpasswd'); assert.equal(await b.main((x) => x.current().allTabs().length), n);
});
