// Baut den Lesemodus für Computer und Handy aus build/lesen/ und Mozillas Readability (Apache-2.0).
//   npm install --no-save @mozilla/readability@0.6.0 esbuild && node build/lesen.mjs
import { build } from 'esbuild';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const pack = async (name) => (await build({ entryPoints: [path.join(here, 'lesen', `${name}.js`)], bundle: true, minify: true, write: false, format: 'iife', globalName: 'L', target: 'chrome110', charset: 'utf8', legalComments: 'none' })).outputFiles[0].text.trim();
const head = '/* Browse42 Lesemodus, erzeugt mit build/lesen.mjs. Enthält Mozilla Readability, Apache-2.0. */';
const files = { 'lesen.js': `${head}(set,host)=>{${await pack('lesen')}return L.toggle(set,host)}`, 'kann.js': `${head}(()=>{${await pack('kann')}return L.run()})()` };
for (const dir of [path.join(here, '../src/lesen'), path.join(here, '../../android/app/src/main/assets')]) {
  fs.mkdirSync(dir, { recursive: true });
  for (const [name, text] of Object.entries(files)) fs.writeFileSync(path.join(dir, name), text);
}
console.log(Object.entries(files).map(([n, t]) => `${n} ${t.length}`).join(', '));
