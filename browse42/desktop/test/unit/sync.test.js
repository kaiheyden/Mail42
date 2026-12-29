'use strict';
const { test, after } = require('node:test');
const assert = require('node:assert');
const { Store } = require('../../src/main/store');
const { Sync, seal, unseal, keyOf, newCode } = require('../../src/main/sync');
const { imapServer } = require('../imap-server');

const vault = { encryptString: (s) => Buffer.from(s), decryptString: (b) => b.toString() };
const until = async (what, fn, ms = 8000) => { const end = Date.now() + ms; for (;;) { const v = fn(); if (v) return v; if (Date.now() > end) throw new Error('Zeit abgelaufen: ' + what); await new Promise((r) => setTimeout(r, 25)); } };
const all = [];
function device(name) {
  const store = new Store(':memory:'), d = { store, tabs: [], got: [] };
  d.sync = new Sync(store, vault, { tabs: () => d.tabs, opened: (o) => d.got.push(o), changed: () => {} }, { tlsOptions: { rejectUnauthorized: false } });
  store.setRaw('sync.name', name);
  store.onVisit = (u, a) => d.sync.visit(u, a); store.onRemoved = (u, a) => d.sync.removed(u, a); store.onCleared = (s) => d.sync.cleared(s);
  d.urls = () => store.history('').map((v) => v.url); d.now = () => { d.sync.dirty = true; d.sync.im?.poke(); };
  all.push(d); return d;
}
after(() => all.forEach((d) => d.sync.stop()));
const real = process.env.IMAP_TEST && JSON.parse(process.env.IMAP_TEST);
async function pair(srv) {
  const login = { mail: srv.user, pass: srv.pass, host: srv.host || '127.0.0.1', port: srv.port }, mac = device('Mac'), phone = device('Handy');
  mac.store.addVisit('https://alt.example/', 'Schon vorher', false, Date.now() - 5000);
  assert.deepEqual(await mac.sync.setup(login), { ok: true }); const code = mac.sync.status().code; await until('Mac da', () => mac.sync.state === 'da');
  return { login, mac, phone, code };
}

test('Verschlüsselung: nur mit dem Code lesbar, Kopf nicht vertauschbar', () => {
  const code = newCode(), k = keyOf(code), raw = seal(k, 'geraet-1234', 'log', { events: [{ u: 'https://geheim.example/ü' }] });
  assert.match(code, /^([A-Z2-9]{4}-){5}[A-Z2-9]{4}$/); assert.ok(!raw.includes('geheim'));
  assert.equal(unseal(keyOf(code.toLowerCase().replaceAll('-', ' ')), raw).data.events[0].u, 'https://geheim.example/ü');
  assert.equal(unseal(keyOf(newCode()), raw).data, null); assert.equal(unseal(k, raw.replace(' log', ' send')).data, null);
});

test('Tabs, Verlauf, Löschen und Senden zwischen zwei Geräten', async () => {
  const srv = real || (await imapServer()); const { login, mac, phone, code } = await pair(srv);
  assert.equal((await phone.sync.setup(login)).needCode, true);
  assert.equal((await phone.sync.setup({ ...login, code: newCode() })).field, 'code');
  assert.equal((await phone.sync.setup({ ...login, pass: 'falsch', code })).field, 'pass');
  assert.deepEqual(await phone.sync.setup({ ...login, code }), { ok: true });
  await until('alter Verlauf', () => phone.urls().includes('https://alt.example/'));
  await until('Geräte sehen sich', () => mac.sync.devices().length === 1 && phone.sync.devices().length === 1);

  phone.tabs = [{ url: 'https://a.example/', title: 'A' }, { url: 'browse42://start/', title: 'Start' }]; phone.store.addVisit('https://a.example/', 'Seite A', true); phone.now();
  await until('Tabs vom Handy', () => mac.sync.devices()[0].tabs.length === 1 && mac.sync.devices()[0].tabs[0].title === 'A'); assert.equal(mac.sync.devices()[0].name, 'Handy');
  await until('Verlauf vom Handy', () => mac.store.history('').some((v) => v.url === 'https://a.example/' && v.title === 'Seite A'));

  assert.ok(mac.sync.send(mac.sync.devices()[0].id, 'https://karte.example/x', 'Karte')); await until('Seite kommt an', () => phone.got.length === 1);
  assert.deepEqual(phone.got[0], { url: 'https://karte.example/x', title: 'Karte', from: 'Mac' }); assert.equal(mac.sync.send('x', 'javascript:alert(1)'), false);

  mac.store.deleteVisit(mac.store.history('').find((v) => v.url === 'https://a.example/').id); await until('Löschen kommt an', () => !phone.urls().includes('https://a.example/'));
  phone.store.addVisit('https://b.example/', 'B', false); phone.now(); await until('B', () => mac.urls().includes('https://b.example/'));
  mac.store.clearHistory(0); await until('Alles gelöscht', () => phone.urls().length === 0); phone.store.addVisit('https://c.example/', 'C', false); phone.now(); await until('C', () => mac.urls().includes('https://c.example/')); assert.deepEqual(mac.urls(), ['https://c.example/']);
  if (!real) {
    // Nach dem Löschen steht auch im Postfach nichts Altes mehr, und je Gerät gibt es nur einen Stand.
    const inside = () => srv.box.get('Browse42').items.map((m) => unseal(keyOf(code), m.raw.toString('latin1')));
    await until('Postfach aufgeräumt', () => !JSON.stringify(inside()).match(/alt\.example|b\.example/) && inside().filter((m) => m.kind === 'state').length === 2);
    srv.kick(); mac.store.addVisit('https://d.example/', 'D', false); mac.now(); await until('nach Abbruch wieder da', () => phone.urls().includes('https://d.example/'), 20000);
  }
  await phone.sync.leave(); await mac.sync.leave(); assert.equal(mac.sync.status().on, false); if (!real) { assert.equal(srv.box.get('Browse42').items.length, 0); srv.close(); }
});

test('Server ohne IDLE und ohne Netz', async () => {
  const srv = await imapServer({ idle: false }), { login, mac } = await pair(srv); assert.equal(mac.sync.error, ''); srv.close();
  const r = await device('X').sync.setup({ ...login }); assert.equal(r.field, 'host');
});
