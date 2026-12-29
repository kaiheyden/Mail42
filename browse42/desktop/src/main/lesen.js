'use strict';
// Lesemodus: Artikel ohne Drumherum, mit Vorlesen. Die Ansicht selbst kommt aus src/lesen (gebaut mit build/lesen.mjs)
// und läuft in der abgeschotteten Welt neben der Seite, wo auch src/preload/page.js läuft.
const fs = require('node:fs');
const path = require('node:path');
const { isWeb } = require('./urls');

const file = (name) => { let t; return () => (t ??= fs.readFileSync(path.join(__dirname, '../lesen', name), 'utf8')); };
const view = file('lesen.js'), can = file('kann.js'), WORLD = 999;
const run = (tab, code) => tab.wc.executeJavaScriptInIsolatedWorld(WORLD, [{ code }]).catch(() => null);

/** Hat die Seite einen Artikel? Dann erscheint das Buch in der Adresszeile. */
function check(tab, wait = 0) {
  clearTimeout(tab.readTimer);
  tab.readTimer = setTimeout(async () => {
    if (!tab.wc || !isWeb(tab.url) || tab.failed || tab.reading) return;
    const url = tab.url, yes = await run(tab, can());
    if (tab.gone || tab.url !== url || tab.reading || !!yes === !!tab.readable) return;
    tab.readable = !!yes; tab.win.pushSoon();
  }, wait);
}
async function toggle(tab) {
  if (!tab.wc || !isWeb(tab.url) || tab.failed) return;
  const set = { ...tab.store.get('reader') }; set.theme ||= tab.app.isDark() ? 'dunkel' : 'hell';
  const open = await run(tab, `(${view()})(${JSON.stringify(set)}, globalThis.__b42host)`);
  if (tab.gone) return;
  if (open === null) tab.win.toast('Auf dieser Seite finde ich keinen Artikel');
  tab.reading = open === true; tab.win.push(); tab.wc?.focus();
}
function message(tab, what, v) {
  if (what === 'closed') { tab.reading = false; tab.win.push(); return check(tab); }
  if (what !== 'save' || !v || typeof v !== 'object') return;
  const old = tab.store.get('reader'), ok = { size: (x) => x >= 14 && x <= 32, serif: (x) => typeof x === 'boolean', theme: (x) => ['hell', 'sepia', 'dunkel'].includes(x), rate: (x) => x >= 0.5 && x <= 3 };
  tab.store.set('reader', { ...old, ...Object.fromEntries(Object.entries(v).filter(([k, x]) => Object.hasOwn(ok, k) && ok[k](x))) });
}
module.exports = { check, toggle, message };
