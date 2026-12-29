'use strict';
// Passwort-Check: schwach, mehrfach benutzt, in einem Datenleck aufgetaucht. Kein Passwort verlässt dafür den Computer:
// An „Have I Been Pwned“ gehen nur die ersten 5 von 40 Zeichen des SHA-1-Werts, verglichen wird hier.
const crypto = require('node:crypto');
const { siteOf } = require('./urls');

const COMMON = /^(passwor[td]|qwert[yz]|hallo|admin|geheim|sommer|winter|willkommen|welcome|letmein|iloveyou|schatz|abc|master|test)/i;
function weak(p) {
  if (p.length < 8 || /^\d+$/.test(p) || new Set(p).size < 5) return true;
  if (COMMON.test(p) && p.length < 14) return true;
  const pool = (/[a-z]/.test(p) ? 26 : 0) + (/[A-Z]/.test(p) ? 26 : 0) + (/\d/.test(p) ? 10 : 0) + (/[^A-Za-z0-9]/.test(p) ? 30 : 0);
  return p.length * Math.log2(pool) < 50;
}
/** range(prefix) liefert die Zeilen „REST:ANZAHL“. Ohne Netz bleibt leaked leer und offline ist true. */
async function check(entries, range) {
  const users = new Map(), out = new Map(), add = (e, why) => out.set(e.id, [...(out.get(e.id) || []), why]);
  for (const e of entries) { const s = users.get(e.password) || new Set(); s.add(siteOf(e.origin)); users.set(e.password, s); }
  let offline = false; const leaked = new Set(), todo = [...users.keys()];
  await Promise.all(Array.from({ length: 6 }, async () => {
    for (let p; !offline && (p = todo.pop()) !== undefined;) {
      const h = crypto.createHash('sha1').update(p).digest('hex').toUpperCase();
      try { if ((await range(h.slice(0, 5))).split(/\r?\n/).some((l) => { const [r, n] = l.split(':'); return r === h.slice(5) && Number(n) > 0; })) leaked.add(p); } catch { offline = true; }
    }
  }));
  for (const e of entries) { if (leaked.has(e.password)) add(e, 'leck'); if (weak(e.password)) add(e, 'schwach'); if (users.get(e.password).size > 1) add(e, 'doppelt'); }
  return { offline, count: entries.length, found: [...out].map(([id, why]) => ({ id, why })) };
}
module.exports = { check, weak };
