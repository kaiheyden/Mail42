'use strict';
// Seite oder PDF per Mail: legt einen fertigen Entwurf ins eigene Postfach. Dort steht er in Mail42 auf jedem Gerät bereit.
// Verschickt wird nie etwas. Benutzt den Zugang aus dem Abgleich.
const crypto = require('node:crypto');

const wrap = (b) => b.toString('base64').replace(/.{1,76}/g, '$&\r\n');
/** Kopfzeile mit Umlauten: in Stücke geteilt, die kein Zeichen zerschneiden. */
function word(text) {
  const t = String(text).replace(/[\r\n\t]+/g, ' ').trim(); if (/^[\x20-\x7e]*$/.test(t) && t.length < 70 && !t.includes('=?')) return t;
  const out = ['']; for (const c of t) { if (Buffer.byteLength(out.at(-1) + c) > 42) out.push(''); out[out.length - 1] += c; }
  return out.map((s) => `=?UTF-8?B?${Buffer.from(s).toString('base64')}?=`).join('\r\n ');
}
function draft({ from, title, url, pdf }) {
  const name = (title || 'Seite').replace(/[\\/:*?"<>|\x00-\x1f]/g, '_').trim().slice(0, 80) || 'Seite', mark = 'b42-' + crypto.randomBytes(12).toString('hex');
  const text = `Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n${wrap(Buffer.from(`\r\n\r\n${title}\r\n${url}\r\n`))}`;
  const head = [...(/^[^\s<>@"]+@[^\s<>@"]+$/.test(from || '') ? [`From: ${from}`] : []), `Subject: ${word(title || url)}`, `Date: ${new Date().toUTCString().replace('GMT', '+0000')}`, `Message-ID: <${crypto.randomUUID()}@browse42>`, 'X-Unsent: 1', 'MIME-Version: 1.0'].join('\r\n');
  if (!pdf) return `${head}\r\n${text}`;
  const file = `Content-Type: application/pdf\r\nContent-Transfer-Encoding: base64\r\nContent-Disposition: attachment; filename*=UTF-8''${encodeURIComponent(name + '.pdf').replace(/['()*]/g, (c) => '%' + c.charCodeAt(0).toString(16).toUpperCase())}\r\n\r\n${wrap(pdf)}`;
  return `${head}\r\nContent-Type: multipart/mixed; boundary="${mark}"\r\n\r\n--${mark}\r\n${text}--${mark}\r\n${file}--${mark}--\r\n`;
}
/** Ordner für Entwürfe: am Kennzeichen erkannt, sonst am Namen. Ohne beides null. */
function draftsFolder(lines) {
  const all = lines.map((p) => {
    const t = p.filter((x) => typeof x === 'string').join(''), lit = p.find((x) => Buffer.isBuffer(x)), m = /^\* LIST \(([^)]*)\) (?:"(\\?.)"|NIL) ?(.*)$/i.exec(t); if (!m) return null;
    const raw = lit ? lit.toString() : m[3].startsWith('"') ? m[3].slice(1, -1).replace(/\\(.)/g, '$1') : m[3];
    return { flags: m[1], name: raw, last: raw.split((m[2] || '/').slice(-1)).pop() };
  }).filter((x) => x && !/\\Noselect/i.test(x.flags));
  return (all.find((x) => /\\Drafts\b/i.test(x.flags)) || all.find((x) => /^(drafts?|entw(ü|&APw-)rfe)$/i.test(x.last)))?.name || null;
}
/** Legt den Entwurf ab. Wirft einen Fehler mit deutschem Text. */
async function putDraft(sync, mail) {
  const im = sync.client(sync.conf, sync.secret().pass);
  try {
    await im.connect(); await im.login(); const folder = draftsFolder((await im.cmd('LIST "" "*"')).lines);
    if (!folder) throw Object.assign(new Error('In deinem Postfach finde ich keinen Ordner für Entwürfe.'), { shown: true });
    im.sock.setTimeout(120000); im.folder = folder;
    await im.append(draft({ from: sync.conf.user, ...mail }), '\\Draft \\Seen');
  } catch (e) {
    throw new Error(e.shown || e.kind === 'login' ? e.message : e.kind === 'nein' ? 'Das Postfach hat den Entwurf abgelehnt. Vielleicht ist die Seite zu groß.' : 'Das Postfach ist gerade nicht erreichbar.');
  } finally { im.logout(); }
}
module.exports = { draft, draftsFolder, putDraft, word };
