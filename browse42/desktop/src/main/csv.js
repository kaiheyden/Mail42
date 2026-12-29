'use strict';

/** Kleiner CSV-Leser nach RFC 4180: Anführungszeichen, Zeilenumbrüche im Feld, Komma oder Semikolon. */
function parseCsv(text) {
  const src = text.replace(/^\uFEFF/, '');
  const firstLine = src.split(/\r?\n/, 1)[0];
  const sep = firstLine.split(';').length > firstLine.split(',').length ? ';' : ',';
  const rows = [];
  let row = [], field = '', quoted = false;
  for (let i = 0; i < src.length; i++) {
    const c = src[i];
    if (quoted) {
      if (c === '"') {
        if (src[i + 1] === '"') { field += '"'; i++; } else quoted = false;
      } else field += c;
    } else if (c === '"' && field === '') quoted = true;
    else if (c === sep) { row.push(field); field = ''; }
    else if (c === '\n' || c === '\r') {
      if (c === '\r' && src[i + 1] === '\n') i++;
      row.push(field); field = '';
      if (row.some((f) => f !== '')) rows.push(row);
      row = [];
    } else field += c;
  }
  row.push(field);
  if (row.some((f) => f !== '')) rows.push(row);
  return rows;
}

/** Export aus dem Google Passwortmanager (auch Edge, Brave, Firefox, Safari): name,url,username,password,note. */
function parsePasswordCsv(text) {
  const rows = parseCsv(text);
  if (!rows.length) return { entries: [], skipped: 0, valid: false };
  const head = rows[0].map((h) => h.trim().toLowerCase());
  const col = (...names) => head.findIndex((h) => names.includes(h));
  const iUrl = col('url', 'website', 'login_uri', 'webseite'), iUser = col('username', 'user', 'login', 'login_username', 'benutzername'),
    iPass = col('password', 'login_password', 'passwort'), iNote = col('note', 'notes', 'notizen');
  if (iUrl < 0 || iPass < 0) return { entries: [], skipped: 0, valid: false };
  const entries = [];
  let skipped = 0;
  for (const r of rows.slice(1)) {
    let origin = '';
    try {
      const raw = (r[iUrl] || '').trim();
      const u = new URL(/^[a-z][a-z0-9+.-]*:\/\//i.test(raw) ? raw : 'https://' + raw);
      if (/^https?:$/.test(u.protocol)) origin = u.origin;
    } catch { /* z. B. android://-Einträge oder leere Zeilen */ }
    if (!origin || !r[iPass]) { skipped++; continue; }
    entries.push({ origin, username: iUser < 0 ? '' : r[iUser] || '', password: r[iPass], note: iNote < 0 ? '' : r[iNote] || '' });
  }
  return { entries, skipped, valid: true };
}

module.exports = { parseCsv, parsePasswordCsv };
