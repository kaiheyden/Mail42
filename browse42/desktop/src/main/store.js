'use strict';
// Alles, was Browse42 sich merkt, in einer lokalen SQLite-Datei. Private Fenster schreiben hier nichts hinein.
const { DatabaseSync } = require('node:sqlite');
const { hostOf } = require('./urls');

const DEFAULTS = {
  theme: 'system', engine: 'google', suggest: true, startup: 'restore', homeMode: 'panik',
  bookmarksBar: true, adblock: true, adblockOff: [], cookieBanner: true, reader: { size: 19, serif: false, theme: '', rate: 1 }, askDownload: false, downloadDir: '',
  savePasswords: true, lockFill: true, spellcheck: true, neverSave: [], mailSpaces: {},
  tiles: [
    { title: 'Google', url: 'https://www.google.com/' },
    { title: 'YouTube', url: 'https://www.youtube.com/' },
    { title: 'Maps', url: 'https://www.google.com/maps' },
    { title: 'Wikipedia', url: 'https://de.wikipedia.org/' },
    { title: 'Tagesschau', url: 'https://www.tagesschau.de/' },
  ],
};

class Store {
  constructor(file) {
    this.db = new DatabaseSync(file);
    this.db.exec(`PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA busy_timeout=3000; PRAGMA secure_delete=ON;
      CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, v TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS pages(url TEXT PRIMARY KEY, title TEXT NOT NULL DEFAULT '', visits INTEGER NOT NULL DEFAULT 0, typed INTEGER NOT NULL DEFAULT 0, last INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS visits(id INTEGER PRIMARY KEY, url TEXT NOT NULL, at INTEGER NOT NULL);
      CREATE INDEX IF NOT EXISTS visits_at ON visits(at);
      CREATE INDEX IF NOT EXISTS visits_url ON visits(url);
      CREATE TABLE IF NOT EXISTS bookmarks(id INTEGER PRIMARY KEY, url TEXT NOT NULL, title TEXT NOT NULL, folder TEXT NOT NULL DEFAULT '', pos REAL NOT NULL);
      CREATE TABLE IF NOT EXISTS icons(host TEXT PRIMARY KEY, data TEXT NOT NULL, at INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS downloads(id INTEGER PRIMARY KEY, url TEXT NOT NULL, file TEXT NOT NULL, size INTEGER NOT NULL, state TEXT NOT NULL, at INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS passwords(id INTEGER PRIMARY KEY, origin TEXT NOT NULL, username TEXT NOT NULL, secret BLOB NOT NULL, note BLOB, at INTEGER NOT NULL, UNIQUE(origin, username));
      CREATE TABLE IF NOT EXISTS permissions(origin TEXT NOT NULL, kind TEXT NOT NULL, allow INTEGER NOT NULL, PRIMARY KEY(origin, kind));`);
    this.cache = new Map();
    this.stmts = new Map();
  }
  q(sql) {
    let s = this.stmts.get(sql);
    if (!s) this.stmts.set(sql, (s = this.db.prepare(sql)));
    return s;
  }
  tx(fn) {
    this.db.exec('BEGIN');
    try { const r = fn(); this.db.exec('COMMIT'); return r; } catch (e) { this.db.exec('ROLLBACK'); throw e; }
  }
  close() { this.db.close(); }

  // Einstellungen
  raw(key) { const r = this.q('SELECT v FROM kv WHERE k=?').get(key); return r ? JSON.parse(r.v) : undefined; }
  setRaw(key, value) { if (value === undefined) { this.q('DELETE FROM kv WHERE k=?').run(key); return; } this.q('INSERT INTO kv VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v').run(key, JSON.stringify(value)); }
  get(key) {
    if (!this.cache.has(key)) this.cache.set(key, this.raw('s.' + key) ?? structuredClone(DEFAULTS[key]));
    return this.cache.get(key);
  }
  set(key, value) {
    if (!(key in DEFAULTS)) throw new Error('Unbekannte Einstellung: ' + key);
    this.setRaw('s.' + key, value);
    this.cache.set(key, value);
  }
  settings() { return Object.fromEntries(Object.keys(DEFAULTS).map((k) => [k, this.get(k)])); }

  // Verlauf
  addVisit(url, title, typed, at = Date.now()) { this.tx(() => this.putVisit(url, title, typed, at)); this.onVisit?.(url, at); }
  putVisit(url, title, typed, at) {
    this.q(`INSERT INTO pages VALUES(?,?,1,?,?) ON CONFLICT(url) DO UPDATE SET visits=visits+1, typed=typed+excluded.typed, last=MAX(last, excluded.last),
      title=CASE WHEN excluded.title<>'' THEN excluded.title ELSE title END`).run(url, title || '', typed ? 1 : 0, at);
    this.q('INSERT INTO visits(url,at) VALUES(?,?)').run(url, at);
  }
  setTitle(url, title) { this.q('UPDATE pages SET title=? WHERE url=?').run(title, url); }
  history(query = '', before = null, limit = 150) {
    const like = '%' + query.replace(/[\\%_]/g, '\\$&') + '%';
    return this.q(`SELECT v.id, v.url, v.at, p.title FROM visits v JOIN pages p ON p.url=v.url
      WHERE v.at < ? AND (v.url LIKE ? ESCAPE '\\' OR p.title LIKE ? ESCAPE '\\') ORDER BY v.at DESC, v.id DESC LIMIT ?`)
      .all(before ?? Number.MAX_SAFE_INTEGER, like, like, limit).map((r) => ({ ...r, icon: this.icon(r.url) }));
  }
  deleteVisit(id) {
    const r = this.q('SELECT url, at FROM visits WHERE id=?').get(id);
    if (!r) return;
    this.dropVisit(r.url, r.at); this.onRemoved?.(r.url, r.at);
  }
  dropVisit(url, at) {
    const r = this.q('SELECT id, url FROM visits WHERE url=? AND at=?').get(url, at);
    if (!r) return;
    this.q('DELETE FROM visits WHERE id=?').run(r.id);
    this.q('DELETE FROM pages WHERE url=? AND NOT EXISTS(SELECT 1 FROM visits WHERE url=?)').run(r.url, r.url);
  }
  clearHistory(since = 0) {
    this.tx(() => { this.dropRange(since, Number.MAX_SAFE_INTEGER); this.db.exec('DELETE FROM icons'); });
    this.onCleared?.(since);
  }
  dropRange(from, to) {
    this.q('DELETE FROM visits WHERE at>=? AND at<=?').run(from, to);
    this.db.exec('DELETE FROM pages WHERE url NOT IN (SELECT url FROM visits)');
  }
  /** Treffer für die Adresszeile: häufig und kürzlich besucht zuerst, jedes Wort muss vorkommen. */
  searchPages(query, limit = 6) {
    const words = query.toLowerCase().split(/\s+/).filter(Boolean).slice(0, 6);
    if (!words.length) return [];
    const where = words.map(() => "(url LIKE ? ESCAPE '\\' OR title LIKE ? ESCAPE '\\')").join(' AND ');
    const args = words.flatMap((w) => { const l = '%' + w.replace(/[\\%_]/g, '\\$&') + '%'; return [l, l]; });
    const now = Date.now();
    const score = (r) => {
      const host = hostOf(r.url).replace(/^www\./, '');
      const days = (now - r.last) / 864e5;
      return (r.visits + r.typed * 4) * (days < 4 ? 1 : days < 14 ? 0.7 : days < 60 ? 0.4 : 0.2) + (host.startsWith(words[0]) ? 50 : 0) - r.url.length / 200;
    };
    return this.q(`SELECT * FROM pages WHERE ${where} ORDER BY last DESC LIMIT 400`).all(...args)
      .map((r) => ({ ...r, score: score(r) })).sort((a, b) => b.score - a.score).slice(0, limit);
  }

  // Seitensymbole, je Host eines
  icon(url) { return this.q('SELECT data FROM icons WHERE host=?').get(hostOf(url))?.data || ''; }
  setIcon(url, data) { this.q('INSERT INTO icons VALUES(?,?,?) ON CONFLICT(host) DO UPDATE SET data=excluded.data, at=excluded.at').run(hostOf(url), data, Date.now()); }

  // Lesezeichen
  bookmarks() { return this.q('SELECT * FROM bookmarks ORDER BY pos').all().map((b) => ({ ...b, icon: this.icon(b.url) })); }
  bookmarkFor(url) { return this.q('SELECT * FROM bookmarks WHERE url=?').get(url); }
  addBookmark({ url, title, folder = '' }) {
    const pos = (this.q('SELECT MAX(pos) m FROM bookmarks').get().m || 0) + 1;
    return Number(this.q('INSERT INTO bookmarks(url,title,folder,pos) VALUES(?,?,?,?)').run(url, title || url, folder, pos).lastInsertRowid);
  }
  updateBookmark(id, { title, url, folder }) { this.q('UPDATE bookmarks SET title=?, url=?, folder=? WHERE id=?').run(title, url, folder || '', id); }
  removeBookmark(id) { this.q('DELETE FROM bookmarks WHERE id=?').run(id); }
  moveBookmark(id, beforeId) {
    const list = this.q('SELECT id FROM bookmarks ORDER BY pos').all().map((r) => r.id).filter((x) => x !== id);
    const i = beforeId == null ? list.length : list.indexOf(beforeId);
    list.splice(i < 0 ? list.length : i, 0, id);
    this.tx(() => list.forEach((x, n) => this.q('UPDATE bookmarks SET pos=? WHERE id=?').run(n + 1, x)));
  }
  importBookmarks(items) {
    let added = 0;
    this.tx(() => {
      for (const b of items) {
        if (this.q('SELECT 1 FROM bookmarks WHERE url=? AND folder=?').get(b.url, b.folder || '')) continue;
        this.addBookmark(b); added++;
      }
    });
    return added;
  }

  // Downloads
  addDownload(d) { return Number(this.q('INSERT INTO downloads(url,file,size,state,at) VALUES(?,?,?,?,?)').run(d.url, d.file, d.size, d.state, d.at).lastInsertRowid); }
  downloads() { return this.q('SELECT * FROM downloads ORDER BY id DESC LIMIT 300').all(); }
  removeDownload(id) { this.q('DELETE FROM downloads WHERE id=?').run(id); }
  clearDownloads() { this.db.exec('DELETE FROM downloads'); }

  // Berechtigungen
  permission(origin, kind) { const r = this.q('SELECT allow FROM permissions WHERE origin=? AND kind=?').get(origin, kind); return r ? !!r.allow : undefined; }
  setPermission(origin, kind, allow) { this.q('INSERT INTO permissions VALUES(?,?,?) ON CONFLICT(origin,kind) DO UPDATE SET allow=excluded.allow').run(origin, kind, allow ? 1 : 0); }
  permissions() { return this.q('SELECT * FROM permissions ORDER BY origin').all(); }
  removePermission(origin, kind) { this.q('DELETE FROM permissions WHERE origin=? AND kind=?').run(origin, kind); }
}

module.exports = { Store, DEFAULTS };
