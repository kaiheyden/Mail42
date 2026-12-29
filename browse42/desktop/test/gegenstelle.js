'use strict';
// Gegenstelle für die Android-Tests: ein Postfach und der echte Abgleich vom Computer, steuerbar über http.
const http = require('node:http');
const { Store } = require('../src/main/store');
const { Sync } = require('../src/main/sync');
const { imapServer } = require('./imap-server');
(async () => {
  const srv = await imapServer(), store = new Store(':memory:'), got = [], tabs = [{ url: 'https://rechner.example/', title: 'Vom Rechner' }];
  const sync = new Sync(store, { encryptString: (s) => Buffer.from(s), decryptString: (b) => b.toString() }, { tabs: () => tabs, opened: (o) => got.push(o), changed: () => {} }, { tlsOptions: { rejectUnauthorized: false } });
  store.onVisit = (u, a) => sync.visit(u, a); store.onCleared = (s) => sync.cleared(s); store.setRaw('sync.name', 'Rechner');
  store.addVisit('https://rechner.example/früher', 'Früher am Rechner', false, Date.now() - 60000);
  await sync.setup({ mail: srv.user, pass: srv.pass, host: '127.0.0.1', port: srv.port });
  http.createServer((q, r) => {
    const u = new URL(q.url, 'http://x');
    if (u.pathname === '/senden') sync.send(sync.devices()[0]?.id, u.searchParams.get('u'), 'Geschickte Seite');
    if (u.pathname === '/leeren') store.clearHistory(0);
    r.end(JSON.stringify({ port: srv.port, user: srv.user, pass: srv.pass, code: sync.status().code, state: sync.state, error: sync.error, devices: sync.devices(), history: store.history('').map((v) => [v.url, v.title]), got, drafts: srv.box.get('Entw&APw-rfe').items.map((m) => m.raw.toString('latin1')) }));
  }).listen(10994, '127.0.0.1', () => console.log('bereit'));
})();
