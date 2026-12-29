'use strict';
// Winziges Postfach für Tests, im Speicher. Kann genau das, was der Abgleich benutzt.
const tls = require('node:tls'), fs = require('node:fs'), path = require('node:path');
function imapServer({ user = 'kai@example.com', pass = 'geheim', idle = true } = {}) {
  const box = new Map([['Entw&APw-rfe', { validity: 3, next: 1, items: [] }]]), clients = new Set(), key = (f) => path.join(__dirname, 'fixtures', f);
  const srv = tls.createServer({ key: fs.readFileSync(key('test.key')), cert: fs.readFileSync(key('test.crt')) }, (s) => {
    const c = { s, folder: null, tag: null }; clients.add(c); s.on('close', () => clients.delete(c)); s.on('error', () => {});
    const say = (...l) => l.forEach((x) => s.write(x + '\r\n')); let buf = Buffer.alloc(0), lit = null, auth = null; say('* OK bereit');
    const list = () => box.get(c.folder);
    const uids = (set) => { const l = list().items, max = l.at(-1)?.uid || 0; return l.filter((m) => set.split(',').some((r) => { let [a, b] = r.split(':').map((x) => (x === '*' ? max : Number(x))); if (b === undefined) b = a; return m.uid >= Math.min(a, b) && m.uid <= Math.max(a, b); })); };
    const run = (line, data) => {
      if (auth) { const t = auth; auth = null; const ok = Buffer.from(line, 'base64').toString() === `\0${user}\0${pass}`; return say(ok ? `${t} OK` : `${t} NO [AUTHENTICATIONFAILED] falsch`); }
      if (c.idle && line === 'DONE') { say(`${c.idle} OK`); c.idle = null; return; }
      const [, tag, cmd, rest = ''] = /^(\S+) (UID \w+|\w+) ?(.*)$/s.exec(line), f = /"([^"]*)"/.exec(rest)?.[1], up = cmd.toUpperCase();
      if (up === 'CAPABILITY') return say(`* CAPABILITY IMAP4rev1 AUTH=PLAIN UIDPLUS${idle ? ' IDLE' : ''}`, `${tag} OK`);
      if (up === 'AUTHENTICATE') { auth = tag; return say('+ '); }
      if (up === 'LIST' && /"\*"/.test(rest)) return say('* LIST (\\HasNoChildren) "/" INBOX', '* LIST (\\HasNoChildren \\Drafts) "/" "Entw&APw-rfe"', `${tag} OK`);
      if (up === 'LIST') return say('* LIST (\\Noselect) "/" ""', `${tag} OK`);
      if (up === 'CREATE') { box.set(f, { validity: 7, next: 1, items: [] }); return say(`${tag} OK`); }
      if (up === 'EXAMINE') return say(`* ${(box.get(f || 'INBOX')?.items || []).length} EXISTS`, `${tag} OK`);
      if (up === 'FETCH') { (box.get('INBOX')?.items || []).forEach((m, i) => { s.write(`* ${i + 1} FETCH (INTERNALDATE "${m.date}" BODY[]<0> {${m.raw.length}}\r\n`); s.write(m.raw); s.write(')\r\n'); }); return say(`${tag} OK`); }
      if (up === 'SELECT') { if (!box.has(f)) return say(`${tag} NO fehlt`); c.folder = f; return say(`* ${list().items.length} EXISTS`, '* OK [UIDVALIDITY 7] ok', `${tag} OK`); }
      if (up === 'APPEND') { const b = box.get(f); b.items.push({ uid: b.next++, raw: data, flags: /\(([^)]*)\)/.exec(rest)?.[1] }); for (const o of clients) if (o.folder === f) o.s.write(`* ${b.items.length} EXISTS\r\n`); return say(`${tag} OK`); }
      if (up === 'UID FETCH') { const head = /HEADER\.FIELDS/.test(rest); for (const m of uids(rest.split(' ')[0])) { const d = head ? Buffer.from((/^X-Browse42:.*$/im.exec(m.raw.toString('latin1'))?.[0] || '') + '\r\n\r\n') : m.raw; s.write(`* ${list().items.indexOf(m) + 1} FETCH (UID ${m.uid} BODY[${head ? 'HEADER.FIELDS (X-BROWSE42)' : ''}] {${d.length}}\r\n`); s.write(d); say(')'); } return say(`${tag} OK`); }
      if (up === 'UID STORE') { uids(rest.split(' ')[0]).forEach((m) => { m.gone = true; }); return say(`${tag} OK`); }
      if (up === 'UID EXPUNGE') { list().items = list().items.filter((m) => !m.gone); return say(`${tag} OK`); }
      if (up === 'IDLE') { c.idle = tag; return say('+ idling'); }
      if (up === 'LOGOUT') { say('* BYE', `${tag} OK`); return s.end(); }
      say(`${tag} OK`);
    };
    s.on('data', (d) => {
      buf = Buffer.concat([buf, d]);
      for (;;) {
        if (lit) { if (buf.length < lit.n + 2) return; const data = Buffer.from(buf.subarray(0, lit.n)), l = lit.line; buf = buf.subarray(lit.n + 2); lit = null; run(l, data); continue; }
        const i = buf.indexOf('\r\n'); if (i < 0) return; const line = buf.subarray(0, i).toString(); buf = buf.subarray(i + 2);
        const m = /\{(\d+)\}$/.exec(line); if (m) { lit = { n: Number(m[1]), line }; say('+ los'); } else run(line);
      }
    });
  });
  return new Promise((r) => srv.listen(0, '127.0.0.1', () => r({ port: srv.address().port, user, pass, box, kick: () => clients.forEach((c) => c.s.destroy()), close: () => { clients.forEach((c) => c.s.destroy()); srv.close(); } })));
}
module.exports = { imapServer };
