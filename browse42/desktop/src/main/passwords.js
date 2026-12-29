'use strict';
// Passwörter liegen nur verschlüsselt auf der Platte. Den Schlüssel verwahrt das System
// (Mac: Schlüsselbund, Windows: Anmeldung). Ohne sicheren Schlüssel speichert Browse42 nichts.
const crypto = require('node:crypto');
const { siteOf, hostOf } = require('./urls');

const bare = (h) => h.replace(/^www\./, '');

class Passwords {
  constructor(store, safeStorage) { this.store = store; this.safe = safeStorage; }

  available() {
    try {
      if (!this.safe.isEncryptionAvailable()) return false;
      return !(process.platform === 'linux' && this.safe.getSelectedStorageBackend?.() === 'basic_text' && !process.env.BROWSE42_TEST);
    } catch { return false; }
  }
  list() {
    return this.store.q('SELECT id, origin, username, at FROM passwords ORDER BY origin, username').all()
      .map((r) => ({ ...r, host: bare(hostOf(r.origin)), icon: this.store.icon(r.origin) }));
  }
  reveal(id) {
    const r = this.store.q('SELECT * FROM passwords WHERE id=?').get(id);
    if (!r) return null;
    return { id: r.id, origin: r.origin, username: r.username, password: this.safe.decryptString(Buffer.from(r.secret)), note: r.note ? this.safe.decryptString(Buffer.from(r.note)) : '' };
  }
  save({ origin, username = '', password, note }) {
    if (!this.available()) throw new Error('Der sichere Speicher des Systems ist nicht verfügbar.');
    this.store.q(`INSERT INTO passwords(origin,username,secret,note,at) VALUES(?,?,?,?,?)
      ON CONFLICT(origin,username) DO UPDATE SET secret=excluded.secret, note=COALESCE(excluded.note,note), at=excluded.at`)
      .run(origin, username, this.safe.encryptString(password), note ? this.safe.encryptString(note) : null, Date.now());
  }
  remove(id) { this.store.q('DELETE FROM passwords WHERE id=?').run(id); }
  import(entries) {
    if (!this.available()) throw new Error('Der sichere Speicher des Systems ist nicht verfügbar.');
    this.store.tx(() => entries.forEach((e) => this.save(e)));
    return entries.length;
  }
  /** Zugänge für eine Seite. Gleicher Host zuerst; andere Hosts derselben Domain nur mit Hinweis (`other`). Nie von https auf http. */
  matches(url) {
    const u = new URL(url);
    const host = bare(u.hostname), site = siteOf(url), ip = /^[\d.]+$|:/.test(u.hostname);
    return this.list().filter((e) => {
      const o = new URL(e.origin);
      if (o.protocol === 'https:' && u.protocol !== 'https:') return false;
      if (ip) return o.host === u.host;
      return bare(o.hostname) === host || siteOf(e.origin) === site;
    }).map((e) => ({ ...e, other: bare(hostOf(e.origin)) !== host }))
      .sort((a, b) => a.other - b.other || b.at - a.at);
  }
  /** Was nach einer Anmeldung zu tun ist: neu speichern, ändern oder nichts. */
  compare(url, username, password) {
    const same = this.matches(url).filter((e) => !e.other || e.username === username);
    const hit = same.find((e) => e.username === username) || (!username && same.length === 1 ? same[0] : null);
    if (!hit) return { action: 'add' };
    return this.reveal(hit.id).password === password ? { action: 'none' } : { action: 'update', id: hit.id, username: hit.username, origin: hit.origin };
  }
}

/** 18 Zeichen in Gruppen, gut lesbar, mit Groß-/Kleinbuchstaben, Ziffer und Sonderzeichen. */
function generatePassword() {
  const sets = ['abcdefghijkmnpqrstuvwxyz', 'ABCDEFGHJKLMNPQRSTUVWXYZ', '23456789'];
  const all = sets.join('');
  const pick = (s) => s[crypto.randomInt(s.length)];
  for (;;) {
    const s = Array.from({ length: 18 }, () => pick(all)).join('');
    if (sets.every((x) => [...s].some((c) => x.includes(c)))) return s.replace(/(.{6})(.{6})(.{6})/, '$1-$2-$3');
  }
}

module.exports = { Passwords, generatePassword };
