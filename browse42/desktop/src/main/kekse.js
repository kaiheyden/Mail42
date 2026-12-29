'use strict';
// Cookie-Banner: lehnt sie ab oder blendet sie aus. Stimmt niemals zu. Regeln und Programm kommen aus autoconsent (siehe build/kekse.mjs).
const fs = require('node:fs');
const path = require('node:path');
const { isWeb } = require('./urls');

const read = (f) => fs.readFileSync(path.join(__dirname, '../kekse', f), 'utf8');
let kit = null;
function load() {
  if (kit) return kit;
  const [main, frame, ...rest] = read('regeln.txt').trimEnd().split('\n');
  const parse = (json) => `JSON.parse(${JSON.stringify(json)})`;
  return (kit = { code: read('kekse.js'), main: parse(main), frame: parse(frame), site: rest.map((l) => { const i = l.indexOf('\t'); return { re: new RegExp(l.slice(0, i)), rule: l.slice(i + 1) }; }) });
}
/** Programm samt den Regeln, die für diese Adresse gelten. */
function script(url, isMain) {
  const k = load();
  return isMain ? `(${k.code})({compact:${k.main},rules:[${k.site.filter((s) => s.re.test(url)).map((s) => s.rule).join()}]})` : `(${k.code})({rules:${k.frame}})`;
}
/** Schaut in jede geladene Seite und ihre Rahmen. `isOn(url der Hauptseite)`, `done(ausgeblendet)`. */
function watch(wc, isOn, done) {
  const run = (frame, isMain) => {
    if (frame.isDestroyed?.() || !isWeb(frame.url) || !isWeb(wc.getURL()) || !isOn(wc.getURL())) return;
    frame.executeJavaScript(script(frame.url, isMain)).then((r) => { if (r) done(r.hidden); }).catch(() => { /* Seite schon wieder weg */ });
  };
  wc.on('dom-ready', () => run(wc.mainFrame, true));
  wc.on('frame-created', (_e, { frame }) => { if (frame?.parent) frame.on('dom-ready', () => run(frame, false)); });
}
module.exports = { watch, script };
