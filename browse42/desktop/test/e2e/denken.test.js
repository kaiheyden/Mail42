'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { site, launch, until } = require('./helpers');
const { aiServer } = require('../ai-server');

test('Deep Thought liest die Seite erst auf Nachfrage und antwortet daneben', async () => {
  const s = await site(), k = await aiServer({ delay: 25 }), b = await launch({ args: [s.url + '/eins'], env: { BROWSE42_AI: JSON.stringify(k.urls) } });
  const shot = async (n) => { if (process.env.BROWSE42_SHOTS) { const png = await b.app.evaluate(async ({ BrowserWindow }) => (await BrowserWindow.getAllWindows()[0].capturePage()).toPNG().toString('base64')); require('node:fs').writeFileSync(`${process.env.BROWSE42_SHOTS}/${n}.png`, Buffer.from(png, 'base64')); await (b.app.windows().find((p) => p.url().includes('denken')))?.screenshot({ path: `${process.env.BROWSE42_SHOTS}/${n}-flaeche.png` }); } };
  await b.page('/eins'); await b.shell.click('#think');
  const p = await until(() => b.app.windows().find((x) => x.url().includes('denken.html')));
  await p.waitForSelector('text=Welche KI soll antworten?'); await shot('denken-einrichten');
  await p.fill('input[type=password]', 'falsch'); await p.click('text=Verbinden'); await p.waitForSelector('text=abgelehnt');
  await p.locator('input[type=password]').first().fill('richtig'); await p.click('text=Verbinden'); await p.waitForSelector('text=Zusammenfassen'); await p.waitForTimeout(700); await shot('denken-leer');
  assert.ok(!k.calls.some((c) => c.path === '/v1/messages'), 'ohne Frage geht nichts hinaus');
  await p.click('text=Zusammenfassen'); await p.waitForSelector('.it li:nth-child(2)'); await p.waitForSelector('[title=Kopieren]');
  const first = k.calls.at(-1).body.messages; assert.match(first[0].content, /<seite titel="Seite \/eins"[\s\S]*Hallo \/eins/);
  await p.fill('#q', 'Und weiter?'); await p.keyboard.press('Enter'); await until(() => k.calls.filter((c) => c.path === '/v1/messages').length === 2);
  const second = k.calls.at(-1).body.messages; assert.equal(second.length, 3); assert.equal(second[2].content, 'Und weiter?', 'dieselbe Seite nur einmal');
  await until(() => b.main((x) => !x.current().panel.busy)); await shot('denken-antwort');
  // Breite: die Seite macht Platz und bekommt ihn zurück.
  const [w, v] = await b.main((x) => [x.current().win.getContentSize()[0], x.current().active.view.getBounds().width]); assert.ok(v < w - 290);
  // Markierte Stelle
  await b.main((x) => x.current().panel.about('Wort Wort')); await p.click('text=Erklären'); await until(() => k.calls.filter((c) => c.path === '/v1/messages').length === 3);
  assert.match(k.calls.at(-1).body.messages.at(-1).content, /^<auswahl>\nWort Wort\n<\/auswahl>/); assert.ok(!k.calls.at(-1).body.messages.at(-1).content.includes('<seite'));
  // Abbrechen behält den Anfang der Antwort, danach geht es normal weiter.
  await until(() => b.main((x) => x.current().panel.turns.at(-1).text)); await p.click('#go'); await until(() => b.main((x) => !x.current().panel.busy && x.current().panel.turns.length === 6));
  // Eine andere Seite wird neu mitgeschickt; abgeschaltet geht nur die Frage hinaus.
  await b.main((x, u) => { x.current().active.load(u + '/zwei'); }, s.url); await until(() => b.main((x) => x.current().active.title === 'Seite /zwei' && !x.current().active.loading));
  await p.click('#context button'); await p.fill('#q', 'Nur so'); await p.keyboard.press('Enter'); await until(() => k.calls.filter((c) => c.path === '/v1/messages').length === 4); assert.equal(k.calls.at(-1).body.messages.at(-1).content, 'Nur so');
  await until(() => b.main((x) => !x.current().panel.busy)); await p.click('[title=Schließen]'); await until(async () => { const [a, c] = await b.main((x) => [x.current().win.getContentSize()[0], x.current().active.view.getBounds().width]); return a === c; });
  await b.app.close(); s.close(); k.close();
});
