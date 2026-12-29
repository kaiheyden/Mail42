'use strict';
// Anmeldecodes aus Mails. Eine Seite bekommt nur einen Code, dessen Absender zur selben Domain gehört. So kann eine
// nachgemachte Seite keinen echten Code abgreifen. Gelesen wird erst, wenn der Nutzer auf „Code aus Mail holen“ tippt.
const { siteOf, hostOf } = require('./urls');

const FAMILY = [['microsoft.com', 'live.com', 'microsoftonline.com', 'outlook.com', 'office.com'], ['amazon.de', 'amazon.com'], ['paypal.de', 'paypal.com'], ['google.com', 'google.de', 'youtube.com'], ['ebay.de', 'ebay.com']];
const family = (site) => FAMILY.find((f) => f.includes(site))?.[0] || site;
const belongs = (from, url) => { const a = siteOf('https://' + from + '/'), b = siteOf(url); return !!a && a.includes('.') && family(a) === family(b); };

const charset = (b, c) => { try { return new TextDecoder(c || 'utf-8').decode(b); } catch { return b.toString('utf8'); } };
const words = (s) => s.replace(/\?=\s+=\?/g, '?==?').replace(/=\?([^?]+)\?([bq])\?([^?]*)\?=/gi, (_m, c, k, t) => charset(/b/i.test(k) ? Buffer.from(t, 'base64') : unquote(t.replace(/_/g, ' ')), c));
const unquote = (t) => Buffer.from(t.replace(/=\r?\n/g, '').replace(/=([0-9A-F]{2})/gi, (_m, h) => String.fromCharCode(parseInt(h, 16))), 'latin1');
const strip = (h) => h.replace(/<(style|script|head)[\s\S]*?<\/\1>/gi, ' ').replace(/<[^>]*>/g, ' ').replace(/&#(\d+);/g, (_m, n) => (n < 65536 ? String.fromCharCode(n) : ' ')).replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&');

function split(raw) {
  const i = raw.search(/\r?\n\r?\n/), head = (i < 0 ? raw : raw.slice(0, i)).replace(/\r?\n[ \t]+/g, ' ');
  return { get: (n) => new RegExp(`^${n}:[ \\t]*(.*)$`, 'im').exec(head)?.[1].trim() || '', body: i < 0 ? '' : raw.slice(i).replace(/^\r?\n\r?\n/, '') };
}
/** Lesbarer Text einer Mail (raw als latin1). */
function textOf(raw, depth = 0) {
  const m = split(raw), type = m.get('Content-Type') || 'text/plain', edge = /boundary="?([^";]+)"?/i.exec(type)?.[1];
  if (/^multipart\//i.test(type) && edge && depth < 6) {
    const parts = m.body.split('--' + edge).slice(1).filter((p) => !p.startsWith('--')).map((p) => p.replace(/^\r?\n/, ''));
    const texts = parts.map((p) => ({ plain: /^text\/plain/i.test(split(p).get('Content-Type') || 'text/plain'), text: textOf(p, depth + 1) }));
    return (/alternative/i.test(type) ? texts.find((t) => t.plain && t.text.trim())?.text : null) ?? texts.map((t) => t.text).join('\n');
  }
  if (!/^text\//i.test(type) || /attachment/i.test(m.get('Content-Disposition'))) return '';
  const enc = m.get('Content-Transfer-Encoding').toLowerCase(), b = enc === 'base64' ? Buffer.from(m.body, 'base64') : enc === 'quoted-printable' ? unquote(m.body) : Buffer.from(m.body, 'latin1');
  const t = charset(b, /charset="?([^";\s]+)/i.exec(type)?.[1]); return /html/i.test(type) ? strip(t) : t;
}
const KEY = /code|\bpin\b|\btan\b|\botp\b|kennwort|passcode|verifi|bestätig|sicherheits|einmal|anmeld|login|sign.?in/gi;
/** Der wahrscheinlichste Code in einem Text, sonst ''. Es muss ein passendes Wort in der Nähe stehen. */
function codeIn(text) {
  const t = text.replace(/https?:\/\/\S+/g, ' ').replace(/\s+/g, ' ').slice(0, 20000), keys = [...t.matchAll(KEY)].map((m) => m.index); let best = null;
  for (const m of t.matchAll(/(?<![\w.,€+/#-])(?:G-)?(\d{3}[ -]\d{3}|\d{4,8}|(?=[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{5,8}|[A-Z0-9]{3,4}-[A-Z0-9]{3,4})(?![\w€%/-]|[.,]\d)/g)) {
    const c = m[1].replace(/[ -]/g, ''); if (!/\d/.test(c) || /^(19|20)\d\d$/.test(c)) continue;
    const near = Math.min(...keys.map((k) => Math.abs(k - m.index) + (k > m.index ? 20 : 0)), 1e9); if (near > 160) continue;
    const score = near - (/^\d{6}$/.test(c) ? 60 : 0); if (!best || score < best.score) best = { c, score };
  }
  return best?.c || '';
}
/** mails: [{raw, at}] neueste zuerst. Ergebnis: {code, from} | {other: Absender} | null */
function pick(mails, url, now = Date.now()) {
  let other = null;
  for (const m of mails) {
    if (now - m.at > 15 * 60e3) continue;
    const h = split(m.raw), from = /@([\w.-]+)>?\s*$/.exec(words(h.get('From')))?.[1]?.toLowerCase(); if (!from) continue;
    const code = codeIn(words(h.get('Subject'))) || codeIn(textOf(m.raw)); if (!code) continue;
    if (belongs(from, url)) return { code, from };
    other ??= from;
  }
  return other ? { other, host: hostOf(url) } : null;
}
module.exports = { pick, codeIn, textOf, belongs };
