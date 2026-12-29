'use strict';
// Abgleich zwischen Geräten über das eigene Postfach. Alles liegt verschlüsselt in einem eigenen Ordner:
//   state  offene Tabs eines Geräts (immer nur die neueste Nachricht je Gerät)
//   log    besuchte und gelöschte Seiten
//   send   eine Seite für ein anderes Gerät, wird nach dem Öffnen gelöscht
// Den Schlüssel kennt nur, wer den Abgleich-Code hat. Er verlässt die Geräte nie.
const crypto = require('node:crypto');
const os = require('node:os');
const dns = require('node:dns').promises;
const { pick: pickCode } = require('./mail-code');
const { Imap } = require('./imap');
const { isWeb } = require('./urls');

const FOLDER = 'Browse42', KEEP = 90 * 864e5, ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const newCode = () => Array.from(crypto.randomBytes(24), (b) => ALPHABET[b % 32]).join('').replace(/(.{4})(?=.)/g, '$1-');
const cleanCode = (c) => String(c || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
const keyOf = (code) => crypto.createHash('sha256').update('browse42-abgleich-v1|' + cleanCode(code)).digest();

function seal(key, dev, kind, data) {
  const iv = crypto.randomBytes(12), c = crypto.createCipheriv('aes-256-gcm', key, iv); c.setAAD(Buffer.from(`${dev}|${kind}`));
  const body = Buffer.concat([iv, c.update(JSON.stringify(data), 'utf8'), c.final(), c.getAuthTag()]).toString('base64').replace(/.{1,76}/g, '$&\r\n');
  return `From: Browse42 <browse42@localhost>\r\nTo: Browse42 <browse42@localhost>\r\nSubject: Browse42 Abgleich (nicht loeschen)\r\nDate: ${new Date().toUTCString().replace('GMT', '+0000')}\r\nMessage-ID: <${crypto.randomUUID()}@browse42>\r\nX-Browse42: ${dev} ${kind}\r\nMIME-Version: 1.0\r\nContent-Type: application/octet-stream\r\nContent-Transfer-Encoding: base64\r\n\r\n${body}`;
}
function unseal(key, raw) {
  const m = /^X-Browse42: ([\w-]{8,40}) (\w+)\s*$/im.exec(raw), i = raw.indexOf('\r\n\r\n'); if (!m || i < 0) return null;
  const out = { dev: m[1], kind: m[2], data: null };
  try {
    const b = Buffer.from(raw.slice(i + 4), 'base64'), d = crypto.createDecipheriv('aes-256-gcm', key, b.subarray(0, 12)); d.setAAD(Buffer.from(`${m[1]}|${m[2]}`)); d.setAuthTag(b.subarray(-16));
    out.data = JSON.parse(Buffer.concat([d.update(b.subarray(12, -16)), d.final()]).toString('utf8'));
  } catch { /* anderer Code oder beschädigt */ }
  return out;
}

const KNOWN = { 'gmail.com': 'imap.gmail.com', 'googlemail.com': 'imap.gmail.com', 'gmx.de': 'imap.gmx.net', 'gmx.net': 'imap.gmx.net', 'web.de': 'imap.web.de', 't-online.de': 'secureimap.t-online.de', 'icloud.com': 'imap.mail.me.com', 'me.com': 'imap.mail.me.com', 'freenet.de': 'mx.freenet.de', 'posteo.de': 'posteo.de', 'mailbox.org': 'imap.mailbox.org' };
const BY_MX = [[/rzone\.de$/, 'imap.strato.de'], [/google(mail)?\.com$/, 'imap.gmail.com'], [/kundenserver\.de$|ionos/, 'imap.ionos.de'], [/one\.com$/, 'imap.one.com'], [/ui-dns|gmx/, 'imap.gmx.net']];
/** Postfach-Server zur Adresse: bekannte Anbieter, sonst nach dem Mail-Eintrag der Domain. */
async function findServer(mail) {
  const domain = String(mail).split('@')[1]?.toLowerCase(); if (!domain) return null;
  if (KNOWN[domain]) return KNOWN[domain];
  try { const mx = (await dns.resolveMx(domain)).map((x) => x.exchange.toLowerCase()); for (const [re, h] of BY_MX) if (mx.some((x) => re.test(x))) return h; } catch { /* dann raten */ }
  return 'imap.' + domain;
}

class Sync {
  /** hooks: tabs() → [{url,title}], opened({url,title,from}), changed() */
  constructor(store, vault, hooks, { tlsOptions } = {}) {
    Object.assign(this, { store, vault, hooks, tlsOptions, state: 'aus', error: '', busy: false });
    store.db.exec('CREATE TABLE IF NOT EXISTS sync_out(id INTEGER PRIMARY KEY, event TEXT NOT NULL)');
  }
  get conf() { return this.store.raw('sync'); }
  get on() { return !!this.conf; }
  get id() { let i = this.store.raw('sync.id'); if (!i) this.store.setRaw('sync.id', (i = crypto.randomUUID())); return i; }
  devices() { const now = Date.now(); return Object.entries(this.store.raw('sync.devices') || {}).map(([id, d]) => ({ id, ...d })).filter((d) => now - d.at < 60 * 864e5).sort((a, b) => b.at - a.at); }
  status() { return { on: this.on, state: this.state, error: this.error, mail: this.conf?.user, code: this.on ? this.secret().code : null, name: this.name, devices: this.devices() }; }
  get name() { return this.store.raw('sync.name') || os.hostname().replace(/\.(local|fritz\.box|lan|home)$/i, '').replace(/-/g, ' '); }
  secret() { return JSON.parse(this.vault.decryptString(Buffer.from(this.conf.secret, 'base64'))); }
  client(c, pass) { return new Imap({ host: c.host, port: c.port || 993, user: c.user, pass, tlsOptions: this.tlsOptions }); }

  /** Wartet bis zu einer Minute auf eine Mail mit Anmeldecode für diese Seite. {code, from} | {other} | null */
  async mailCode(url, alive = () => true, ms = 60000) {
    const im = this.client(this.conf, this.secret().pass), end = Date.now() + ms; let other = null;
    try {
      await im.connect(); await im.login();
      while (alive()) { const r = pickCode(await im.recent(), url); if (r?.code) return r; other = r; if (Date.now() > end) break; await new Promise((t) => setTimeout(t, 2000)); }
      return other;
    } finally { await im.logout(); }
  }

  /** Einrichten. Ohne Code ist es das erste Gerät, dann entsteht ein neuer. */
  async setup({ mail, pass, host, port, code }) {
    const c = { user: String(mail).trim(), host: String(host || '').trim() || (await findServer(mail)), port: Number(port) || 993 };
    if (code && cleanCode(code).length !== 24) return { error: 'Der Abgleich-Code hat 24 Zeichen.', field: 'code' };
    const im = this.client(c, pass);
    try {
      await im.connect(); await im.login(); await im.open(FOLDER);
      const old = (await im.fetch('1:*')).map((m) => ({ uid: m.uid, m: unseal(keyOf(code || ''), m.raw) })).filter((x) => x.m);
      if (code && old.length && !old.some((x) => x.m.data)) return { error: 'Der Code passt nicht zu den anderen Geräten.', field: 'code' };
      if (code && !old.length) return { error: 'In diesem Postfach ist noch kein anderes Gerät eingerichtet.', field: 'code' };
      if (!code && old.length) return { error: 'Hier gleicht schon ein anderes Gerät ab. Bitte gib dessen Code ein.', field: 'code', needCode: true };
    } catch (e) {
      return e.kind === 'login' ? { error: /gmail/.test(c.host) ? 'Anmeldung abgelehnt. Google verlangt hier ein App-Passwort.' : e.message, field: 'pass' } : { error: e.kind === 'ordner' ? e.message : `${c.host} ist nicht erreichbar (${e.message}).`, field: 'host', host: c.host };
    } finally { await im.logout(); }
    this.store.setRaw('sync', { ...c, secret: this.vault.encryptString(JSON.stringify({ pass, code: code ? cleanCode(code).replace(/(.{4})(?=.)/g, '$1-') : newCode() })).toString('base64') });
    this.store.setRaw('sync.seen', { validity: 0, uid: 0 }); this.store.setRaw('sync.devices', {});
    // Was dieses Gerät schon kennt, bekommen die anderen gleich mit.
    this.store.tx(() => { this.store.db.exec('DELETE FROM sync_out'); for (const v of this.store.q('SELECT url u, at a FROM visits WHERE at>? ORDER BY at DESC LIMIT 3000').all(Date.now() - KEEP).reverse()) this.queue({ k: 'v', ...v }); });
    this.start(); return { ok: true };
  }
  async leave() {
    const c = this.conf, s = c && this.secret(); this.stop(); this.state = 'aus';
    this.store.db.exec("DELETE FROM kv WHERE k IN ('sync','sync.seen','sync.devices','sync.cleared','sync.state'); DELETE FROM sync_out"); this.hooks.changed();
    if (!c) return;
    const im = this.client(c, s.pass);
    try { await im.connect(); await im.login(); await im.open(FOLDER); const key = keyOf(s.code); await im.remove((await im.fetch('1:*')).filter((m) => unseal(key, m.raw)?.dev === this.id).map((m) => m.uid)); } catch { /* Reste stören nicht, sie sind verschlüsselt */ }
    await im.logout();
  }

  // ---------- Was hier passiert ----------
  queue(e) { this.store.q('INSERT INTO sync_out(event) VALUES(?)').run(JSON.stringify(e)); }
  visit(url, at) { if (this.on && isWeb(url)) { this.queue({ k: 'v', u: url, a: at }); this.soon(15000); } }
  removed(url, at) { if (this.on) { this.queue({ k: 'd', u: url, a: at }); this.rewrite = true; this.soon(300); } }
  cleared(since) { if (this.on) { const a = Date.now(); this.store.db.exec("DELETE FROM sync_out WHERE event LIKE '{\"k\":\"v\"%'"); this.queue({ k: 'c', s: since, a }); this.remember(since, a); this.rewrite = true; this.soon(300); } }
  tabsChanged() { if (this.on) this.soon(4000); }
  send(to, url, title) { if (!this.on || !isWeb(url)) return false; this.queue({ k: 's', to, u: url, t: title }); this.soon(0); return true; }
  soon(ms) { const at = Date.now() + ms; if (this.timer && this.due <= at) return; clearTimeout(this.timer); this.due = at; this.timer = setTimeout(() => { this.timer = null; this.dirty = true; this.im?.poke(); }, ms); }

  // ---------- Verbindung ----------
  start() { if (!this.on || this.running) return; this.running = {}; this.dirty = true; this.loop(this.running); }
  stop() { this.running = null; clearTimeout(this.timer); this.timer = null; clearTimeout(this.nap); this.napDone?.(); this.im?.logout(); this.im = null; }
  now() { this.dirty = true; if (this.im) this.im.poke(); else this.napDone?.(); }
  set(state, error = '') { if (this.state === state && this.error === error) return; this.state = state; this.error = error; this.hooks.changed(); }
  async loop(me) {
    let wait = 5000;
    while (this.running === me) {
      const { pass, code } = this.secret(), im = this.client(this.conf, pass);
      try {
        this.set(this.state === 'da' ? 'da' : 'verbindet'); await im.connect(); await im.login(); const { validity } = await im.open(FOLDER);
        if (this.running !== me) return im.logout();
        this.im = im; this.key = keyOf(code); im.sock.setTimeout(12 * 60000);
        if (this.store.raw('sync.seen').validity !== validity) this.store.setRaw('sync.seen', { validity, uid: 0 });
        while (this.running === me) {
          await this.receive(im);
          if (this.dirty) { this.dirty = false; await this.push(im); }
          this.set('da'); wait = 5000;
          if (!this.dirty) await im.idle(9 * 60000);
        }
      } catch (e) {
        if (this.running !== me) return;
        this.dirty = true; this.set(e.kind === 'login' ? 'passwort' : 'weg', e.kind === 'login' ? e.message : 'Keine Verbindung zum Postfach. Neuer Versuch läuft.');
        if (e.kind === 'login') wait = 3600e3;
      } finally { if (this.im === im) this.im = null; im.end(); }
      await new Promise((r) => { this.napDone = r; this.nap = setTimeout(r, wait); }); wait = Math.min(wait * 2, 300000);
    }
  }
  async receive(im) {
    const seen = this.store.raw('sync.seen'), list = (await im.fetch(`${seen.uid + 1}:*`)).filter((m) => m.uid > seen.uid).sort((a, b) => a.uid - b.uid); if (!list.length) return;
    const drop = [], open = [], devices = this.store.raw('sync.devices') || {}; let changed = false;
    this.store.tx(() => {
      for (const { uid, raw } of list) {
        const m = unseal(this.key, raw); if (!m?.data) continue;
        if (m.dev === this.id) continue;
        changed = true;
        if (m.kind === 'state') { const d = m.data; if (!devices[m.dev] || devices[m.dev].at <= d.at) devices[m.dev] = { name: String(d.name).slice(0, 60), os: String(d.os).slice(0, 20), at: Number(d.at) || 0, tabs: (d.tabs || []).filter((t) => isWeb(t.url)).slice(0, 300).map((t) => ({ url: String(t.url), title: String(t.title || '').slice(0, 300) })) }; }
        else if (m.kind === 'log') for (const e of m.data.events || []) this.apply(e);
        else if (m.kind === 'send' && m.data.to === this.id) { drop.push(uid); if (isWeb(m.data.url)) open.push({ url: m.data.url, title: String(m.data.title || ''), from: devices[m.dev]?.name || 'einem anderen Gerät' }); }
      }
      this.store.setRaw('sync.devices', devices); this.store.setRaw('sync.seen', { ...seen, uid: list.at(-1).uid });
    });
    open.forEach((o) => this.hooks.opened(o)); if (changed) this.hooks.changed(); await im.remove(drop);
  }
  remember(s, a) { this.store.setRaw('sync.cleared', [...(this.store.raw('sync.cleared') || []), [s, a]].slice(-30)); }
  apply(e) {
    const s = this.store;
    if (e.k === 'v' && isWeb(e.u) && e.a > Date.now() - KEEP && e.a < Date.now() + 864e5) {
      if ((s.raw('sync.cleared') || []).some(([a, b]) => e.a >= a && e.a <= b) || s.q('SELECT 1 FROM visits WHERE url=? AND at=?').get(e.u, e.a)) return;
      s.putVisit(String(e.u), String(e.t || '').slice(0, 500), false, e.a);
    } else if (e.k === 'd') { s.dropVisit(e.u, e.a); this.rewrite = true; } else if (e.k === 'c') { s.dropRange(e.s, e.a); this.remember(e.s, e.a); this.rewrite = true; }
  }
  async push(im) {
    const rows = this.store.q('SELECT id, event FROM sync_out ORDER BY id LIMIT 4000').all(), events = rows.map((r) => JSON.parse(r.event));
    const title = (u) => this.store.q('SELECT title FROM pages WHERE url=?').get(u)?.title || '';
    for (const e of events.filter((x) => x.k === 's')) await im.append(seal(this.key, this.id, 'send', { to: e.to, url: e.u, title: e.t }));
    const log = events.filter((x) => x.k !== 's').map((e) => (e.k === 'v' ? { ...e, t: title(e.u) } : e));
    if (log.length) await im.append(seal(this.key, this.id, 'log', { events: log }));
    if (rows.length) this.store.q('DELETE FROM sync_out WHERE id<=?').run(rows.at(-1).id);
    if (rows.length === 4000) this.dirty = true;
    const tabs = this.hooks.tabs().filter((t) => isWeb(t.url)).slice(0, 300), mark = JSON.stringify([this.name, tabs]), last = this.store.raw('sync.state');
    if (last?.mark !== mark || Date.now() - last.at > 864e5) { const at = Date.now(); await im.append(seal(this.key, this.id, 'state', { name: this.name, os: process.platform, at, tabs })); this.store.setRaw('sync.state', { mark, at }); }
    await this.tidy(im);
  }
  /** Eigene alte Nachrichten wegräumen: nur der neueste Stand bleibt, viele kleine Logs werden zu einem. */
  async tidy(im) {
    const heads = (await im.cmd('UID FETCH 1:* (UID BODY.PEEK[HEADER.FIELDS (X-BROWSE42)])')).lines.map((p) => { const t = p.map(String).join(' '), m = /X-Browse42: ([\w-]+) (\w+)/i.exec(t), u = /UID (\d+)/i.exec(t); return m && u && { uid: Number(u[1]), dev: m[1], kind: m[2] }; }).filter((x) => x && x.dev === this.id).sort((a, b) => a.uid - b.uid);
    const states = heads.filter((h) => h.kind === 'state').slice(0, -1).map((h) => h.uid), logs = heads.filter((h) => h.kind === 'log').map((h) => h.uid);
    if (logs.length > 25 || (this.rewrite && logs.length)) {
      const all = (await im.fetch(logs.join(','))).sort((a, b) => a.uid - b.uid).flatMap((m) => unseal(this.key, m.raw)?.data?.events || []), min = Date.now() - KEEP;
      const gone = new Set(all.filter((e) => e.k === 'd').map((e) => e.a + e.u)), clears = [...all.filter((e) => e.k === 'c').map((e) => [e.s, e.a]), ...(this.store.raw('sync.cleared') || [])];
      const keep = all.filter((e) => e.a > min && (e.k !== 'v' || (!gone.has(e.a + e.u) && !clears.some(([s, a]) => e.a >= s && e.a <= a) && this.store.q('SELECT 1 FROM visits WHERE url=? AND at=?').get(e.u, e.a))));
      if (keep.length) await im.append(seal(this.key, this.id, 'log', { events: keep })); states.push(...logs); this.rewrite = false;
    }
    await im.remove(states);
  }
}
module.exports = { Sync, seal, unseal, keyOf, newCode, cleanCode, findServer };
