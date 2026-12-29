'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { site, launch, until } = require('./helpers');
const { imapServer } = require('../imap-server');

test('Zwei Browser gleichen Tabs und Verlauf ab und schicken sich Seiten', async () => {
  const s = await site(), srv = await imapServer(), [a, b] = await Promise.all([launch(), launch()]);
  const setup = async (x, code) => {
    await x.main((y) => y.current().openInternal('geraete')); const p = await x.page('browse42://geraete'); await p.waitForSelector('text=Verbinden');
    if (code) await p.click('text=Weiteres Gerät'); const f = (l) => p.locator(`label:has-text("${l}") input`);
    await f('E-Mail-Adresse').fill(srv.user); await f('Passwort des Postfachs').fill(srv.pass); await p.click('summary'); await f('IMAP-Server').fill('127.0.0.1'); await f('Port').fill(String(srv.port)); if (code) await f('Abgleich-Code').fill(code);
    await p.click('button.main'); await p.waitForSelector('text=Verbunden'); return p;
  };
  await a.main((x) => x.store.setRaw('sync.name', 'Rechner A')); await b.main((x) => x.store.setRaw('sync.name', 'Rechner B'));
  const pa = await setup(a), code = await pa.locator('.code').innerText(); await a.main((x, u) => { x.current().addTab({ url: u + '/eins' }, { background: true }); }, s.url); const pb = await setup(b, code);
  await b.main((x) => x.sync.now()); await until(() => pb.locator('.dev:has-text("Rechner A") .line:has-text("Seite /eins")').isVisible().catch(() => false), 15000);
  if (process.env.BROWSE42_SHOTS) await pb.screenshot({ path: process.env.BROWSE42_SHOTS + '/geraete.png' });
  await until(() => b.main((x) => x.store.history('').some((v) => v.url.endsWith('/eins'))), 20000);
  await until(() => a.main((x) => x.sync.devices().length)); await a.main((x, u) => { x.sync.send(x.sync.devices()[0].id, u + '/geschickt', 'x'); }, s.url);
  await until(() => b.main((x) => x.current().active.title === 'Seite /geschickt'));
  // Seite als PDF: Entwurf im Postfach, für Mail42
  await b.main((x) => x.mailDraft(x.current().active, true)); const mail = srv.box.get('Entw&APw-rfe').items[0].raw.toString(); assert.match(mail, /Subject: Seite \/geschickt/); assert.match(Buffer.from(mail.split('Content-Type: application/pdf')[1].split('\r\n\r\n')[1], 'base64').toString('latin1'), /^%PDF-/);
  await Promise.all([a.app.close(), b.app.close()]); s.close(); srv.close();
});
