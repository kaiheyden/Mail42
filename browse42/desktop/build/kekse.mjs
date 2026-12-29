// Baut die Dateien, mit denen Browse42 Cookie-Banner ablehnt, aus dem Projekt autoconsent von DuckDuckGo (MPL-2.0).
// Auffrischen:  npm install --no-save @duckduckgo/autoconsent@latest esbuild && node build/kekse.mjs
//   kekse.js    Programm, als Ausdruck: (({compact, rules}) => Promise)
//   regeln.txt  Zeile 1: Regeln für jede Seite, Zeile 2: Regeln für eingebettete Rahmen, danach je Zeile: Adressmuster TAB Regel
import { build } from 'esbuild';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
const require = createRequire(import.meta.url), here = path.dirname(new URL(import.meta.url).pathname);
const { encodeRules } = require('@duckduckgo/autoconsent'), root = path.join(path.dirname(require.resolve('@duckduckgo/autoconsent')), '..');
const all = JSON.parse(fs.readFileSync(path.join(root, 'rules/rules.json'), 'utf8')).autoconsent.map(({ test, _metadata, ...r }) => r), version = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8')).version;
const slim = (r) => JSON.stringify(r, (k, v) => (k === 'comment' ? undefined : v));
const generic = all.filter((r) => !r.runContext?.urlPattern && r.runContext?.main !== false), frame = all.filter((r) => r.runContext?.frame), site = all.filter((r) => r.runContext?.urlPattern && r.runContext?.main !== false);
const { index, ...compact } = encodeRules(generic, null, { selfTests: false });
const rules = [JSON.stringify(compact), `[${frame.map(slim).join()}]`, ...site.map((r) => r.runContext.urlPattern + '\t' + slim(r))].join('\n') + '\n';
const out = await build({
  bundle: true, minify: true, write: false, format: 'iife', globalName: 'K', target: 'chrome100', legalComments: 'none',
  stdin: { resolveDir: path.join(here, '..'), contents: `
import AutoConsent from '@duckduckgo/autoconsent';
export const start = ({ compact, rules }) => new Promise((done) => {
  setTimeout(done, 60000);
  // Nur ablehnen oder ausblenden, niemals zustimmen.
  new AutoConsent(async (m) => { if (m.type === 'autoconsentDone') done({ hidden: !!m.isCosmetic }); }).initialize({ autoAction: 'optOut', isMainWorld: true, heuristicMode: 'reject', logs: { errors: false } }, { autoconsent: rules || [], compact });
});` },
});
const code = `/* Aus @duckduckgo/autoconsent ${version}, MPL-2.0, https://github.com/duckduckgo/autoconsent */((a)=>{${out.outputFiles[0].text};return K.start(a)})`;
for (const dir of ['../src/kekse', '../../android/app/src/main/assets']) { fs.mkdirSync(path.join(here, dir), { recursive: true }); fs.writeFileSync(path.join(here, dir, 'kekse.js'), code); fs.writeFileSync(path.join(here, dir, 'regeln.txt'), rules); }
console.log(version, 'Regeln:', generic.length, 'allgemein,', frame.length, 'für Rahmen,', site.length, 'für einzelne Seiten.', code.length, rules.length);
