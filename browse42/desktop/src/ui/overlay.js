'use strict';
const root = document.getElementById('root'), cmd = window.ui.cmd;
const params = new URLSearchParams(location.search);
const dark = (on) => document.documentElement.classList.toggle('dark', !!on);
dark(params.get('dark') === '1');

// ---------- Vorschläge ----------
const KIND = { search: 'search', url: 'globe', tab: 'tab', bookmark: 'star', history: 'clock' };
window.ui.on('suggest', ({ items, dark: d }) => {
  dark(d);
  root.replaceChildren(h('div.card.suggest', { role: 'listbox' }, items.map((it, i) => h('button.sug' + (i === 0 ? '.on' : ''), { role: 'option', onmousedown: (e) => { e.preventDefault(); cmd('pick', i, e.metaKey || e.ctrlKey || e.button === 1); } },
    it.kind !== 'search' && it.icon ? fav(it.icon, KIND[it.kind]) : icon(KIND[it.kind]), h('span.t.cut', {}, it.text), it.sub ? h('span.sub.cut', {}, it.sub) : null))));
});
window.ui.on('mark', (n) => root.querySelectorAll('.sug').forEach((el, i) => el.classList.toggle('on', i === n)));

// ---------- Suche in der Seite ----------
let findInput, count;
if (params.get('slot') === 'find') {
  findInput = h('input', { placeholder: 'In Seite suchen', spellcheck: false, 'aria-label': 'In Seite suchen', oninput: () => cmd('find', findInput.value),
    onkeydown: (e) => { if (e.key === 'Escape') cmd('find-close'); if (e.key === 'Enter') cmd('find', findInput.value, { next: true, forward: !e.shiftKey }); } });
  count = h('span');
  root.append(h('div.card.find', {}, findInput, count, h('button.ib', { title: 'Vorheriger', onclick: () => cmd('find', findInput.value, { next: true, forward: false }) }, icon('up')),
    h('button.ib', { title: 'Nächster', onclick: () => cmd('find', findInput.value, { next: true, forward: true }) }, icon('dn')), h('button.ib', { title: 'Schließen', onclick: () => cmd('find-close') }, icon('close'))));
  window.ui.on('find-open', (d) => { dark(d.dark); findInput.focus(); findInput.select(); if (findInput.value) cmd('find', findInput.value); });
  window.ui.on('found', ({ n, of }) => { count.textContent = findInput.value ? (of ? `${n} von ${of}` : 'Nichts') : ''; });
}

// ---------- Status und Hinweis ----------
window.ui.on('status', (d) => { dark(d.dark); root.replaceChildren(h('div.status.cut', {}, d.text)); });
window.ui.on('toast', (d) => { dark(d.dark); root.replaceChildren(h('div.toast.cut', { role: 'status' }, d.text)); });

// ---------- Karten ----------
const reply = (v) => cmd('reply', v);
const btn = (label, cls, value) => h('button.btn' + cls, { onclick: () => reply(typeof value === 'function' ? value() : value) }, label);
const head = (ic, title, text, warn) => h('div.row', {}, h('div.chip' + (warn ? '.warn' : ''), {}, icon(ic)), h('div.grow', {}, h('h2', {}, title), text ? h('p', { style: 'margin-top:1px' }, text) : null));
const enter = (fn) => ({ onkeydown: (e) => { if (e.key === 'Enter') reply(fn()); } });
const val = (id) => document.getElementById(id).value;

const CARDS = {
  'prompt-perm': (d) => [head(d.kind === 'geolocation' ? 'globe' : 'shield', d.host, `möchte ${d.label} nutzen.`), h('div.acts', {}, btn('Nein', '', false), btn('Erlauben', '.main', true))],
  cert: (d) => [head('warn', 'Verbindung nicht sicher', d.host, true), h('p', { style: 'margin-top:12px' }, 'Das Zertifikat ist ungültig. Bei eigenen Geräten im Netz, etwa Router oder Rekorder, ist das normal. Im Internet kann jemand mitlesen.'), h('p', { style: 'font-size:11.5px' }, d.error),
    h('div.acts', {}, btn('Trotzdem öffnen', '.quiet.left', true), btn('Zurück', '.main', false))],
  login: (d) => { const v = () => ({ username: val('u'), password: val('p') }); return [head('key', d.proxy ? 'Anmeldung am Proxy' : 'Anmelden', d.host), h('label.f', {}, 'Name', h('input.field', { id: 'u', autofocus: true, ...enter(v) })), h('label.f', {}, 'Passwort', h('input.field', { id: 'p', type: 'password', ...enter(v) })), h('div.acts', {}, btn('Abbrechen', '', null), btn('Anmelden', '.main', v))]; },
  external: (d) => [head('tab', `${d.app} öffnen?`, `${d.host || 'Die Seite'} möchte ein Programm starten.`), h('div.acts', {}, btn('Nein', '', null), btn('Öffnen', '.main', true))],
  bookmark: (d) => {
    const v = () => ({ title: val('t'), folder: val('o').trim() });
    return [h('h2', {}, d.added ? 'Gemerkt' : 'Lesezeichen'), h('label.f', {}, 'Name', h('input.field', { id: 't', value: d.title, autofocus: true, ...enter(v) })),
      h('label.f', {}, 'Ordner', h('input.field', { id: 'o', value: d.folder, placeholder: 'Leiste', list: 'folders', ...enter(v) }), h('datalist', { id: 'folders' }, d.folders.map((f) => h('option', { value: f })))),
      h('div.acts', {}, btn('Entfernen', '.quiet.danger.left', { remove: true }), btn('Fertig', '.main', v))];
  },
  'save-password': (d) => { const v = () => ({ save: true, username: d.update ? d.username : val('u') }); return [head('key', d.update ? 'Passwort ändern?' : 'Passwort merken?', d.host), d.update ? h('p', { style: 'margin-top:12px' }, d.username || 'Ohne Benutzername') : h('label.f', {}, 'Benutzername', h('input.field', { id: 'u', value: d.username, ...enter(v) })),
    h('div.acts', {}, btn('Nie', '.quiet.left', { never: true }), btn('Später', '', null), btn(d.update ? 'Ändern' : 'Merken', '.main', v))]; },
  site: (d) => [
    h('div.row', {}, h('div.grow', {}, h('h2.cut', {}, d.host), h('p', { style: 'margin-top:1px' }, d.secure ? 'Sicher verbunden' : d.exception ? 'Verschlüsselt, aber Zertifikat ungültig' : 'Nicht verschlüsselt: andere können mitlesen'))),
    h('div.sect.row', {}, h('div.grow', {}, h('b', { style: 'font-weight:500' }, 'Schutz vor Werbung'), h('p', { style: 'margin-top:1px' }, d.shield ? `${d.blocked.toLocaleString('de')} auf dieser Seite blockiert` : d.shieldAll ? 'Auf dieser Seite aus' : 'Überall aus'), d.banner ? h('p', { style: 'margin-top:1px' }, `Cookie-Banner ${d.banner}`) : null),
      h('input.switch', { type: 'checkbox', checked: d.shield, 'aria-label': 'Schutz vor Werbung', onchange: (e) => reply({ shield: e.target.checked }) })),
    d.perms.length ? h('div.sect', {}, d.perms.map((p) => h('div.row', { style: 'min-height:30px' }, h('span.grow', {}, `${p.allow ? 'Darf' : 'Darf nicht'}: ${p.label}`), h('button.ib', { title: 'Zurücksetzen', onclick: () => reply({ forget: p.kind }) }, icon('close'))))) : null,
    h('div.sect.row', {}, h('span.grow', {}, d.cookies === 1 ? '1 Cookie' : `${d.cookies} Cookies`), btn('Daten löschen', '', { cookies: true })),
  ],
  downloads: (d) => [h('div.row', { style: 'margin-bottom:10px' }, h('h2.grow', {}, 'Downloads'), h('button.btn.quiet', { onclick: () => cmd('show-page', 'downloads') }, 'Alle')),
    h('div.list', {}, d.items.length ? d.items.map((x) => h('div.item', { ondblclick: () => cmd('download-action', x.id, 'open'), onclick: (e) => { if (x.state === 'done' && !e.target.closest('button')) cmd('download-action', x.id, 'open'); } }, icon('file'),
      h('div.grow', {}, h('div.cut', {}, x.name), x.state === 'progress' && x.total ? h('div.prog', {}, h('i', { style: `width:${(x.received / x.total) * 100}%` })) : null, h('small.cut', {}, downloadText(x))),
      x.state === 'progress' ? [h('button.ib', { title: x.paused ? 'Weiter' : 'Anhalten', onclick: () => cmd('download-action', x.id, x.paused ? 'resume' : 'pause') }, icon(x.paused ? 'play' : 'pause')), h('button.ib', { title: 'Abbrechen', onclick: () => cmd('download-action', x.id, 'cancel') }, icon('close'))]
        : x.state === 'done' ? h('button.ib', { title: 'Im Ordner zeigen', onclick: () => cmd('download-action', x.id, 'show') }, icon('folder')) : h('button.ib', { title: 'Nochmal', onclick: () => cmd('download-action', x.id, 'retry') }, icon('reload')))) : h('p', { style: 'margin:0 8px' }, 'Noch nichts geladen.'))],
  code: () => [h('button.item', { onclick: () => reply({ fetch: true }) }, icon('key'), h('div.grow', {}, 'Code aus Mail holen', h('small', {}, 'Nur, wenn der Absender zu dieser Seite gehört')))],
  pw: (d) => [d.suggestion ? h('button.item', { onclick: () => reply({ suggestion: true }) }, icon('key'), h('div.grow', {}, 'Sicheres Passwort nehmen', h('small', { style: 'font-family:ui-monospace,monospace' }, d.suggestion))) : null,
    ...d.list.map((e) => h('button.item', { onclick: () => reply({ id: e.id }) }, fav(e.icon, 'key'), h('div.grow', {}, h('div.cut', {}, e.username || 'Ohne Benutzername'), e.other ? h('small.cut', {}, `von ${e.host}`) : h('small', {}, '••••••••')))),
    h('button.item.foot', { onclick: () => reply({ manage: true }) }, icon('gear'), 'Passwörter verwalten')],
};
let current = null;
window.ui.on('popover', ({ id, kind, data, dark: d }) => {
  dark(d);
  const fresh = current !== id; current = id;
  const card = h('div.card' + (kind === 'pw' || kind === 'code' ? '.pw' : ''), { role: 'dialog' }, CARDS[kind](data).filter(Boolean));
  if (!fresh) card.style.animation = 'none';
  root.replaceChildren(h('div', { id: 'pop' }, card));
  const r = document.getElementById('pop').getBoundingClientRect();
  cmd('popover-size', { id, width: Math.ceil(r.width), height: Math.ceil(r.height) });
  if (fresh) { const f = card.querySelector('[autofocus]'); if (f) { f.focus(); f.select(); } }
});
window.ui.on('clear', () => { if (params.get('slot') === 'popover') root.replaceChildren(); });
if (params.get('slot') === 'popover') addEventListener('keydown', (e) => { if (e.key === 'Escape') reply(null); });
