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
    if (u.pathname === '/code') { r.setHeader('content-type', 'text/html; charset=utf-8'); return r.end('<!doctype html><meta name=viewport content="width=device-width"><title>Codeseite</title><h1>Bestätigen</h1><label>Bestätigungscode <input id=c></label>'); }
    if (u.pathname === '/mail') {
      const d = new Date(), date = `${String(d.getUTCDate()).padStart(2)}-${d.toUTCString().slice(8, 11)}-${d.getUTCFullYear()} ${d.toISOString().slice(11, 19)} +0000`;
      if (!srv.box.has('INBOX')) srv.box.set('INBOX', { items: [] }); srv.box.get('INBOX').items.push({ date, raw: Buffer.from(`From: Dienst <x@${u.searchParams.get('from')}>\r\nSubject: Anmeldung\r\n\r\nDein Code lautet ${u.searchParams.get('code')}.\r\n`) });
    }
    if (u.pathname === '/leeren') store.clearHistory(0);
    r.end(JSON.stringify({ port: srv.port, user: srv.user, pass: srv.pass, code: sync.status().code, state: sync.state, error: sync.error, devices: sync.devices(), history: store.history('').map((v) => [v.url, v.title]), got, drafts: srv.box.get('Entw&APw-rfe').items.map((m) => m.raw.toString('latin1')) }));
  }).listen(10994, '127.0.0.1', () => console.log('bereit'));
})();
