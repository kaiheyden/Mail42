'use strict';
// Kleiner IMAP-Zugang, nur was der Abgleich braucht: ein Ordner, anhängen, lesen, löschen, auf Neues warten.
const net = require('node:net');
const tls = require('node:tls');

const quote = (s) => '"' + String(s).replace(/[\\"]/g, '\\$&') + '"';
class ImapError extends Error { constructor(m, kind) { super(m); this.kind = kind; } }

class Imap {
  constructor({ host, port = 993, user, pass, tlsOptions = {} }) {
    Object.assign(this, { host, port, user, pass, tlsOptions, n: 0, buf: Buffer.alloc(0), parts: [], need: 0, waiting: null, closed: false, caps: '' });
    this.lock = Promise.resolve();
  }
  connect() {
    return new Promise((ok, no) => {
      const fail = (e) => { this.end(e); no(new ImapError(e.message, 'netz')); };
      const s = (this.sock = tls.connect({ host: this.host, port: this.port, ...(net.isIP(this.host) ? {} : { servername: this.host }), ...this.tlsOptions }));
      s.setTimeout(20000, () => fail(new Error('Zeit abgelaufen'))); s.setKeepAlive(true, 60000);
      s.on('error', fail); s.on('close', () => this.end(new Error('Verbindung beendet')));
      this.waiting = { greet: true, ok: () => ok(this), no: fail, lines: [] };
      s.on('data', (d) => this.read(d));
    });
  }
  end(e) {
    if (this.closed) return; this.closed = true; this.sock?.destroy();
    const w = this.waiting; this.waiting = null; w?.no(new ImapError(e?.message || 'Verbindung beendet', 'netz')); this.wake?.();
  }
  read(d) {
    this.buf = Buffer.concat([this.buf, d]);
    if (this.buf.length > 64e6) return this.end(new Error('Antwort zu groß'));
    for (;;) {
      if (this.need) { if (this.buf.length < this.need) return; this.parts.push(this.buf.subarray(0, this.need)); this.buf = this.buf.subarray(this.need); this.need = 0; }
      const i = this.buf.indexOf('\r\n'); if (i < 0) return;
      const line = this.buf.subarray(0, i).toString('utf8'); this.buf = this.buf.subarray(i + 2); this.parts.push(line);
      const lit = /\{(\d+)\}$/.exec(line); if (lit) { this.need = Number(lit[1]); if (!this.need) this.parts.push(Buffer.alloc(0)); if (this.need > 60e6) return this.end(new Error('Antwort zu groß')); continue; }
      const parts = this.parts; this.parts = []; this.line(parts);
    }
  }
  line(parts) {
    const t = String(parts[0]), w = this.waiting;
    if (/^\* \d+ EXISTS/i.test(t)) this.poke();
    if (/^\* BYE/i.test(t) && !w?.bye) return this.end(new Error('Server hat beendet'));
    if (!w) return;
    if (w.greet) { this.waiting = null; return w.ok(); }
    if (t.startsWith('+')) { if (w.more) { const m = w.more; w.more = null; m(); } return; }
    if (t.startsWith(w.tag + ' ')) { this.waiting = null; const st = t.slice(w.tag.length + 1); return /^OK/i.test(st) ? w.ok({ lines: w.lines, text: st }) : w.no(new ImapError(st, 'nein')); }
    w.lines.push(parts);
  }
  /** Ein Befehl nach dem anderen. `literal` wird nach der Aufforderung des Servers geschickt. */
  cmd(text, { literal, more } = {}) {
    const run = () => new Promise((ok, no) => {
      if (this.closed) return no(new ImapError('Nicht verbunden', 'netz'));
      const tag = 'b' + ++this.n;
      this.waiting = { tag, ok, no, lines: [], bye: text === 'LOGOUT', more: more || (literal != null ? () => { this.sock.write(literal); this.sock.write('\r\n'); } : null) };
      this.sock.write(`${tag} ${text}${literal != null && !more ? ` {${Buffer.byteLength(literal)}}` : ''}\r\n`);
    });
    const p = this.lock.then(run); this.lock = p.catch(() => {}); return p;
  }
  async login() {
    this.caps = (await this.cmd('CAPABILITY')).lines.map((p) => String(p[0])).join(' ').toUpperCase();
    try {
      if (/AUTH=PLAIN/.test(this.caps)) await this.cmd('AUTHENTICATE PLAIN', { more: () => this.sock.write(Buffer.from(`\0${this.user}\0${this.pass}`).toString('base64') + '\r\n') });
      else await this.cmd(`LOGIN ${quote(this.user)} ${quote(this.pass)}`);
    } catch (e) { throw e.kind === 'nein' ? new ImapError('Benutzername oder Passwort stimmt nicht.', 'login') : e; }
    this.caps = (await this.cmd('CAPABILITY')).lines.map((p) => String(p[0])).join(' ').toUpperCase();
  }
  /** Eigener Ordner. Manche Server erlauben Ordner nur unterhalb des Posteingangs. */
  async open(name) {
    const sep = /^\* LIST \([^)]*\) "(.)"/i.exec(String((await this.cmd('LIST "" ""')).lines[0]?.[0]))?.[1] || '.';
    for (const f of [name, `INBOX${sep}${name}`]) {
      for (const make of [false, true]) {
        try {
          if (make) await this.cmd(`CREATE ${quote(f)}`);
          const r = await this.cmd(`SELECT ${quote(f)}`); this.folder = f;
          return { validity: Number(/UIDVALIDITY (\d+)/i.exec(r.lines.map((p) => p[0]).join(' '))?.[1] || 0) };
        } catch (e) { if (e.kind !== 'nein') throw e; }
      }
    }
    throw new ImapError('Der Ordner lässt sich im Postfach nicht anlegen.', 'ordner');
  }
  append(message, flags = '\\Seen') { return this.cmd(`APPEND ${quote(this.folder)} (${flags})`, { literal: message }); }
  /** Alle Nachrichten ab einer Nummer: [{uid, raw}] */
  async fetch(range) {
    const r = await this.cmd(`UID FETCH ${range} (UID BODY.PEEK[])`);
    return r.lines.filter((p) => /^\* \d+ FETCH/i.test(String(p[0]))).map((p) => ({ uid: Number(/UID (\d+)/i.exec(p.filter((x) => typeof x === 'string').join(' '))?.[1]), raw: p.find((x) => Buffer.isBuffer(x))?.toString('latin1') || '' })).filter((m) => m.uid);
  }
  /** Die jüngsten Mails im Posteingang, neueste zuerst: [{raw, at}]. Nur lesend, nichts wird als gelesen markiert. */
  async recent(count = 8) {
    const n = Number(/\* (\d+) EXISTS/i.exec((await this.cmd('EXAMINE INBOX')).lines.map((p) => p[0]).join('\n'))?.[1] || 0); if (!n) return [];
    const r = await this.cmd(`FETCH ${Math.max(1, n - count + 1)}:${n} (INTERNALDATE BODY.PEEK[]<0.150000>)`);
    return r.lines.filter((p) => /^\* \d+ FETCH/i.test(String(p[0]))).map((p) => ({ at: Date.parse(/INTERNALDATE "([^"]+)"/i.exec(p.filter((x) => typeof x === 'string').join(' '))?.[1].trim().replace(/-/g, ' ').replace(/ (\d{4})$/, ' +$1') || ''), raw: p.find((x) => Buffer.isBuffer(x))?.toString('latin1') || '' })).filter((m) => m.at).reverse();
  }
  async remove(uids) {
    if (!uids.length) return;
    const set = uids.join(','); await this.cmd(`UID STORE ${set} +FLAGS.SILENT (\\Deleted)`);
    await this.cmd(/UIDPLUS/.test(this.caps) ? `UID EXPUNGE ${set}` : 'EXPUNGE');
  }
  /** Wartet, bis der Server etwas Neues meldet, `poke()` ruft oder die Zeit um ist. */
  async idle(ms) {
    let timer; const wait = new Promise((r) => { this.wake = r; timer = setTimeout(r, ms); });
    if (this.poked) this.wake();
    if (!/\bIDLE\b/.test(this.caps)) { await wait; clearTimeout(timer); this.poked = false; if (!this.closed) await this.cmd('NOOP'); return; }
    const done = this.cmd('IDLE', { more: () => wait.then(() => !this.closed && this.sock.write('DONE\r\n')) });
    done.catch(() => {}); await wait; clearTimeout(timer); this.poked = false; await done;
  }
  poke() { this.poked = true; this.wake?.(); }
  async logout() { try { await Promise.race([this.cmd('LOGOUT'), new Promise((r) => setTimeout(r, 1500))]); } catch { /* egal */ } this.end(); }
}
module.exports = { Imap, ImapError };
