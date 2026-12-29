'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { site, launch, until } = require('./helpers');
let s, b;
test.before(async () => { s = await site(); b = await launch(); });
test.after(async () => { await b.app.close(); s.close(); });
const go = (url) => b.main((x, u) => x.current().active.load(u), url);
const state = () => b.main((x) => x.current().active.state());
const inside = (code) => b.main((x, c) => x.current().active.wc.executeJavaScriptInIsolatedWorld(999, [{ code: c }]), code);

test('Lesemodus: Knopf nur bei Artikeln, Ansicht, Einstellungen, Zurück', async () => {
  await go(s.url + '/eins'); await until(async () => (await state()).title === 'Seite /eins'); assert.equal((await state()).readable, false); assert.equal(await b.shell.isHidden('#read'), true);
  await go(s.url + '/artikel'); await until(async () => (await state()).readable);
  await b.shell.click('#read'); await until(async () => (await state()).reading);
  const text = await inside('__b42lesen.text'); assert.match(text, /Warum ausgerechnet 42\?[\s\S]*Erstens:[\s\S]*Und nun\?/); assert.doesNotMatch(text, /Jetzt kaufen|Impressum/); assert.equal(text.split('Warum ausgerechnet 42?').length, 2);
  if (process.env.FOTOS) { await new Promise((r) => setTimeout(r, 500)); require('node:fs').writeFileSync(process.env.FOTOS + '/lesen.png', Buffer.from(await b.main(async (x) => (await x.current().active.wc.capturePage()).toPNG().toString('base64')), 'base64')); }
  await inside('__b42lesen.change({ size: 23 }); __b42lesen.change({ theme: "sepia" }); __b42host.save({ size: 900, fremd: 1 })');
  assert.deepEqual(await until(() => b.main((x) => x.store.get('reader').theme && x.store.get('reader'))), { size: 23, serif: false, theme: 'sepia', rate: 1 });
  await b.main((x) => x.current().back()); await until(async () => !(await state()).reading); assert.equal((await state()).url, s.url + '/artikel');
  assert.equal(await inside('getComputedStyle(document.body).display'), 'block');
});
test('Vorlesen geht Absatz für Absatz durch, mit Pause', async () => {
  await inside(`window.said = []; Object.defineProperty(window, 'speechSynthesis', { value: { getVoices: () => [], cancel() {}, speak(u) { said.push(u.text); window.u = u; } } }); 0`);
  await b.main((x) => x.current().command('read')); await until(async () => (await state()).reading);
  await inside('__b42lesen.talk(); 0'); await inside('u.onend(); 0'); await inside('u.onend(); 0');
  const said = await inside('said'); assert.equal(said[0], 'Warum ausgerechnet 42?'); assert.match(said[1], /^Die Antwort/); assert.ok(said.every((t) => t.length <= 400));
  await inside('window.alt = u; __b42lesen.talk(); 0'); await inside('alt.onend(); 0'); assert.equal((await inside('said')).length, said.length, 'In der Pause bleibt es still');
  await inside('__b42lesen.talk(); 0'); assert.equal((await inside('said')).pop(), said[said.length - 1], 'Danach geht es an derselben Stelle weiter');
  await go(s.url + '/eins'); await until(async () => (await state()).title === 'Seite /eins'); const x = await state(); assert.equal(x.reading, false); assert.equal(x.readable, false);
});
