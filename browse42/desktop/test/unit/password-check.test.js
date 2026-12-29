'use strict';
const test = require('node:test'), assert = require('node:assert'), crypto = require('node:crypto');
const { check, weak } = require('../../src/main/password-check');
test('Schwache Passwörter', () => {
  for (const p of ['kurz1', '12345678901', 'aaaaaaaaaaaa', 'Passwort2024', 'hundkatze']) assert.ok(weak(p), p);
  for (const p of ['x7Kp2m-Qw9rTz-Lh4vBn', 'pferd batterie klammer heft']) assert.ok(!weak(p), p);
});
test('Leck und doppelt, und nur 5 Zeichen gehen hinaus', async () => {
  const good = 'x7Kp2m-Qw9rTz-Lh4vBn', bad = 'Zx9-lange-geleakte-Zeile', h = crypto.createHash('sha1').update(bad).digest('hex').toUpperCase(), asked = [];
  const list = [{ id: 1, origin: 'https://a.example', password: good }, { id: 2, origin: 'https://www.b.example', password: bad }, { id: 3, origin: 'https://c.example', password: bad }, { id: 4, origin: 'https://x.a.example', password: good }];
  const r = await check(list, async (p) => { asked.push(p); return `0000:3\r\n${p === h.slice(0, 5) ? h.slice(5) + ':42' : 'FFFF:0'}`; });
  assert.deepEqual(r.found, [{ id: 2, why: ['leck', 'doppelt'] }, { id: 3, why: ['leck', 'doppelt'] }]); assert.ok(asked.length === 2 && asked.every((p) => /^[0-9A-F]{5}$/.test(p)));
  assert.equal((await check(list, async () => { throw new Error('kein Netz'); })).offline, true);
});
