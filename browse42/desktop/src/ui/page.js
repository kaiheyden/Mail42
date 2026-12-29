'use strict';
const app = document.getElementById('app'), call = window.b42.call, page = location.hostname;
let info;
const ib = (ic, title, onclick) => h('button.ib', { title, 'aria-label': title, onclick }, icon(ic));
const empty = (text) => h('div.empty', {}, h('b', {}, '42'), text);
const openLink = (url) => ({ onclick: (e) => { if (!e.target.closest('button, input')) call('open', url, e.metaKey || e.ctrlKey); }, onauxclick: (e) => { if (e.button === 1) call('open', url, true); } });
const later = (fn, ms = 160) => { let t; return () => { clearTimeout(t); t = setTimeout(fn, ms); }; };

/** Kleines Formular. `fields`: [Name, Beschriftung, Wert, Typ]. Liefert Werte oder null. */
function form(title, text, fields, ok = 'Sichern', danger = false) {
  return new Promise((resolve) => {
    const inputs = {};
    const d = h('dialog', {}, h('h2', {}, title), text ? h('p', {}, text) : null,
      fields.map(([k, label, value, type, extra]) => type === 'check' ? h('label.c', {}, label, (inputs[k] = h('input.switch', { type: 'checkbox', checked: value })))
        : type === 'select' ? h('label.c', {}, label, (inputs[k] = h('select.pick', {}, extra.map(([v, l]) => h('option', { value: v }, l)))))
          : h('label.f', {}, label, (inputs[k] = h('input.field', { type: type || 'text', value: value ?? '', spellcheck: false, ...(extra || {}) })))),
      h('div.acts', {}, h('button.btn', { onclick: () => done(null) }, 'Abbrechen'), h('button.btn' + (danger ? '.danger' : '.main'), { onclick: submit }, ok)));
    const done = (v) => { d.close(); d.remove(); resolve(v); };
    function submit() { done(Object.fromEntries(Object.entries(inputs).map(([k, i]) => [k, i.type === 'checkbox' ? i.checked : i.value]))); }
    d.addEventListener('cancel', (e) => { e.preventDefault(); done(null); });
    d.addEventListener('keydown', (e) => { if (e.key === 'Enter' && e.target.tagName === 'INPUT') { e.preventDefault(); submit(); } });
    document.body.append(d); d.showModal();
  });
}
const notice = (title, text) => form(title, text, [], 'Gut');
const head = (title, ...right) => h('div.top', {}, h('h1', {}, title), right);

// ---------- Startseite ----------
let editTiles = false;
async function start() {
  document.title = 'Neuer Tab';
  if (info.isPrivate) {
    app.replaceChildren(h('div.start', {}, h('div.mark', {}, '42'), h('div.word', {}, 'PRIVAT'), askBox(), h('p.secret-note', {}, 'Verlauf, Cookies und Eingaben verschwinden, wenn du das letzte private Fenster schließt. Downloads und Lesezeichen bleiben. Dein Internetanbieter und die Webseiten sehen dich trotzdem.')));
    return;
  }
  const tiles = await call('tiles');
  let from = null;
  const box = h('div.tiles' + (editTiles ? '.editing' : ''), {}, tiles.map((t, i) => {
    const el = h('div.tile', { title: t.pretty, role: 'link', tabIndex: 0, draggable: editTiles, onkeydown: (e) => { if (e.key === 'Enter') el.click(); },
      onclick: async (e) => {
        if (e.target.closest('.kill')) { await call('removeTile', i); return start(); }
        if (!editTiles) return call('open', t.url, e.metaKey || e.ctrlKey);
        await tileForm(i, t);
      }, onauxclick: (e) => { if (e.button === 1) call('open', t.url, true); },
      ondragstart: () => { from = i; }, ondragover: (e) => { if (from != null) { e.preventDefault(); el.classList.add('over'); } }, ondragleave: () => el.classList.remove('over'),
      ondrop: async (e) => { e.preventDefault(); if (from != null && from !== i) await call('moveTile', from, i); start(); } },
    h('div.face', {}, t.icon ? fav(t.icon) : t.title[0]?.toUpperCase() || '?'), h('span.cut', {}, t.title), h('button.kill', { title: 'Entfernen', 'aria-label': 'Entfernen' }, icon('close')));
    return el;
  }), editTiles || !tiles.length ? h('div.tile', { role: 'button', tabIndex: 0, onclick: () => tileForm(null, {}) }, h('div.face', {}, icon('plus')), h('span', {}, 'Neu')) : null);
  app.replaceChildren(h('div.start', {}, h('div.halo', {}, h('i'), h('i')), h('div.mark', {}, '42'), h('div.word', {}, 'BROWSE42'), askBox(), box,
    h('div.foot', {}, info.settings.homeMode === 'panik' ? 'Keine Panik.' : ''), h('button.btn.quiet.corner', { onclick: () => { editTiles = !editTiles; start(); } }, editTiles ? 'Fertig' : 'Anpassen')));
}
function askBox() {
  const input = h('input', { placeholder: 'Suchen oder Adresse eingeben', spellcheck: false, 'aria-label': 'Suche', onkeydown: (e) => { if (e.key === 'Enter' && input.value.trim()) call('search', input.value); } });
  return h('label.ask', {}, icon('search'), input);
}
async function tileForm(i, t) {
  const v = await form(i == null ? 'Neue Kachel' : 'Kachel ändern', '', [['title', 'Name', t.title], ['url', 'Adresse', t.url]]);
  if (v && !(await call('saveTile', i, v.title, v.url))) await notice('Adresse fehlt', 'Bitte eine Adresse wie heise.de eintragen.');
  start();
}

// ---------- Verlauf ----------
const dayName = (ts) => {
  const d = new Date(ts), now = new Date(), days = Math.round((new Date(now.getFullYear(), now.getMonth(), now.getDate()) - new Date(d.getFullYear(), d.getMonth(), d.getDate())) / 864e5);
  return days === 0 ? 'Heute' : days === 1 ? 'Gestern' : d.toLocaleDateString('de', { weekday: 'long', day: 'numeric', month: 'long', ...(d.getFullYear() !== now.getFullYear() ? { year: 'numeric' } : {}) });
};
const bareUrl = (u) => u.replace(/^https?:\/\/(www\.)?/, '').replace(/\/$/, '');
function verlauf() {
  document.title = 'Verlauf';
  const q = h('input.field', { placeholder: 'Verlauf durchsuchen', oninput: later(() => load(true)) }), list = h('div');
  let before = null, day = '', more = true, busy = false, run = 0;
  const load = async (fresh) => {
    if (busy && !fresh) return;
    busy = true; const mine = ++run;
    if (fresh) { before = null; day = ''; more = true; }
    const rows = await call('history', q.value, before);
    if (mine !== run) return;
    if (fresh) list.replaceChildren();
    for (const r of rows) {
      const name = dayName(r.at);
      if (name !== day) { day = name; list.append(h('div.day', {}, name)); }
      const el = h('div.line', openLink(r.url), h('time', {}, new Date(r.at).toLocaleTimeString('de', { hour: '2-digit', minute: '2-digit' })), fav(r.icon), h('div.grow.two', {}, h('span.cut', {}, r.title || bareUrl(r.url)), h('small.cut', {}, bareUrl(r.url))),
        h('div.do', {}, ib('trash', 'Aus dem Verlauf löschen', async () => { await call('deleteVisit', r.id); el.remove(); })));
      list.append(el);
    }
    more = rows.length === 150; before = rows.at(-1)?.id ?? null; busy = false;
    if (!list.children.length) list.append(empty(q.value ? 'Nichts gefunden.' : 'Noch kein Verlauf.'));
  };
  app.replaceChildren(h('div.wrap', {}, head('Verlauf', q, h('button.btn', { onclick: async () => { if (await clearData()) load(true); } }, 'Löschen …')), list));
  addEventListener('scroll', () => { if (more && !busy && innerHeight + scrollY > document.body.scrollHeight - 600) load(); });
  load(true); q.focus();
}
async function clearData() {
  const v = await form('Browserdaten löschen', '', [['hours', 'Verlauf aus', '', 'select', [['1', 'der letzten Stunde'], ['24', 'den letzten 24 Stunden'], ['168', 'den letzten 7 Tagen'], ['0', 'der ganzen Zeit']]], ['history', 'Verlauf', true, 'check'], ['cookies', 'Cookies und Seitendaten (alle, du wirst abgemeldet)', false, 'check'], ['cache', 'Zwischenspeicher (alles)', false, 'check']], 'Löschen', true);
  if (!v) return false;
  await call('clear', { ...v, hours: Number(v.hours) }); return true;
}

// ---------- Lesezeichen ----------
function lesezeichen() {
  document.title = 'Lesezeichen';
  const q = h('input.field', { placeholder: 'Lesezeichen durchsuchen', oninput: () => draw() }), list = h('div'); let all = [];
  const load = async () => { all = await call('bookmarks'); draw(); };
  let from = null;
  const draw = () => {
    const words = q.value.toLowerCase().split(/\s+/).filter(Boolean), hit = all.filter((b) => words.every((w) => `${b.title} ${b.url} ${b.folder}`.toLowerCase().includes(w)));
    const folders = ['', ...new Set(hit.map((b) => b.folder).filter(Boolean))];
    list.replaceChildren(...folders.flatMap((f) => {
      const items = hit.filter((b) => b.folder === f); if (!items.length) return [];
      return [h('div.day', {}, f || 'Leiste'), ...items.map((b) => h('div.line', { ...openLink(b.url), draggable: !words.length, ondragstart: () => { from = b.id; }, ondragover: (e) => { if (from != null) e.preventDefault(); }, ondrop: async (e) => { e.preventDefault(); if (from !== b.id) await call('moveBookmark', from, b.id); from = null; load(); } },
        fav(b.icon), h('div.grow.two', {}, h('span.cut', {}, b.title), h('small.cut', {}, b.pretty)), h('div.do', {},
          ib('edit', 'Bearbeiten', async () => { const v = await form('Lesezeichen', '', [['title', 'Name', b.title], ['url', 'Adresse', b.url], ['folder', 'Ordner (leer = Leiste)', b.folder]]); if (v && !(await call('updateBookmark', b.id, v))) await notice('Adresse fehlt', 'Bitte eine gültige Adresse eintragen.'); load(); }),
          ib('trash', 'Löschen', async () => { await call('removeBookmark', b.id); load(); }))))];
    }));
    if (!hit.length) list.append(empty(all.length ? 'Nichts gefunden.' : 'Noch keine Lesezeichen. Der Stern in der Adresszeile merkt eine Seite.'));
  };
  app.replaceChildren(h('div.wrap', {}, head('Lesezeichen', q, h('button.btn', { onclick: importMarks }, 'Importieren …')), list));
  window.b42.on('changed', (t) => { if (t === 'bookmarks') load(); });
  load();
}
async function importMarks() {
  const sources = await call('importSources');
  const v = await form('Lesezeichen importieren', sources.length ? 'Browse42 übernimmt sie direkt aus deinem bisherigen Browser.' : 'Exportiere sie im anderen Browser als HTML-Datei.', [['from', 'Woher', '', 'select', [...sources.map((s, i) => [String(i), s]), ['file', 'Datei (HTML) …']]]], 'Importieren');
  if (!v) return;
  const r = v.from === 'file' ? await call('importFile') : await call('importFrom', Number(v.from));
  if (r) await notice(r.added ? `${r.added} Lesezeichen übernommen` : 'Alles schon da', r.added < r.total ? `${r.total - r.added} gab es schon.` : '');
  else if (v.from !== 'file') await notice('Das hat nicht geklappt', 'Die Lesezeichen ließen sich nicht lesen.');
}

// ---------- Downloads ----------
function downloads() {
  document.title = 'Downloads';
  const list = h('div');
  const load = async () => {
    const all = await call('downloads'); let day = '';
    list.replaceChildren(...all.flatMap((d) => {
      const act = (w) => () => call('downloadAction', d.id, w), n = dayName(d.at), out = n !== day ? [h('div.day', {}, (day = n))] : [];
      out.push(h('div.line', { ondblclick: act('open') }, icon('file'), h('div.grow', {}, h('div.cut', { style: d.exists ? '' : 'opacity:.55;text-decoration:line-through' }, d.name), d.state === 'progress' && d.total ? h('div.prog', {}, h('i', { style: `width:${(d.received / d.total) * 100}%` })) : null, h('small.cut', {}, `${downloadText(d)} · ${bareUrl(d.url).split('/')[0]}`)),
        d.state === 'progress' ? [ib(d.paused ? 'play' : 'pause', d.paused ? 'Weiter' : 'Anhalten', act(d.paused ? 'resume' : 'pause')), ib('close', 'Abbrechen', act('cancel'))]
          : h('div.do', {}, d.state === 'done' && d.exists ? [ib('eye', 'Öffnen', act('open')), ib('folder', 'Im Ordner zeigen', act('show'))] : ib('reload', 'Nochmal laden', act('retry')), ib('trash', 'Aus der Liste nehmen', act('remove')))));
      return out;
    }));
    if (!all.length) list.append(empty('Noch nichts geladen.'));
  };
  app.replaceChildren(h('div.wrap', {}, head('Downloads', h('button.btn', { onclick: () => call('clearDownloads') }, 'Liste leeren')), list));
  window.b42.on('changed', (t) => { if (t === 'downloads') load(); });
  load();
}

// ---------- Passwörter ----------
function passwoerter() {
  document.title = 'Passwörter';
  const q = h('input.field', { placeholder: 'Passwörter durchsuchen', oninput: () => draw() }), list = h('div'), tip = h('div'); let all = [], help = false;
  const load = async () => { all = await call('passwords'); draw(); };
  const imp = async () => { const r = await call('importPasswords'); if (!r) return; if (r.error) await notice('Nicht importiert', r.error); else { help = false; if (r.skipped) await notice('Fertig', `${r.skipped} Einträge ohne Webadresse oder Passwort wurden ausgelassen.`); } load(); };
  const edit = async (e) => {
    const full = e ? await call('reveal', e.id) : {}; if (!full) return;
    const v = await form(e ? 'Zugang' : 'Neuer Zugang', '', [['url', 'Webseite', full.origin], ['username', 'Benutzername', full.username], ['password', 'Passwort', full.password], ['note', 'Notiz', full.note]]);
    if (v && !(await call('savePassword', e?.id, v))) await notice('Nicht gesichert', 'Webseite und Passwort werden gebraucht.');
    load();
  };
  const draw = () => {
    const words = q.value.toLowerCase().split(/\s+/).filter(Boolean), hit = all.filter((e) => words.every((w) => `${e.host} ${e.username}`.toLowerCase().includes(w)));
    tip.replaceChildren(...(!info.passwords ? [h('div.tip', {}, 'Der sichere Speicher des Systems ist nicht verfügbar. Browse42 speichert deshalb keine Passwörter.')]
      : help || !all.length ? [h('div.tip', {}, h('b', {}, 'Passwörter von Google übernehmen'), h('ol', {}, h('li', {}, 'Google Passwortmanager öffnen und dort auf Einstellungen gehen.'), h('li', {}, '„Passwörter exportieren“ wählen. Google speichert eine CSV-Datei.'), h('li', {}, 'Die Datei hier auswählen. Danach kann Browse42 sie gleich löschen.')),
        h('button.btn.main', { onclick: imp }, 'Datei wählen …'), ' ', h('button.btn.quiet', { onclick: () => call('open', 'https://passwords.google.com/options', true) }, 'Google Passwortmanager öffnen'))] : []));
    list.replaceChildren(...hit.map((e) => h('div.line', { ondblclick: () => edit(e) }, fav(e.icon, 'key'), h('div.grow.two', {}, h('span.cut', {}, e.host), h('small.cut', {}, e.username || 'Ohne Benutzername')),
      h('div.do', {}, ib('globe', 'Seite öffnen', () => call('open', e.origin, true)), e.username ? ib('copy', 'Benutzername kopieren', () => call('copyText', e.username)) : null, ib('key', 'Passwort kopieren', () => call('copyPassword', e.id)), ib('edit', 'Anzeigen und ändern', () => edit(e)),
        ib('trash', 'Löschen', async () => { if (await form('Zugang löschen?', `${e.host} ${e.username}`, [], 'Löschen', true)) { await call('removePassword', e.id); load(); } })))));
    if (all.length && !hit.length) list.append(empty('Nichts gefunden.'));
  };
  app.replaceChildren(h('div.wrap', {}, head('Passwörter', q, h('button.btn', { onclick: () => { help = !help; draw(); } }, 'Importieren …'), h('button.btn', { onclick: () => edit(null) }, 'Neu')), tip, list));
  window.b42.on('changed', (t) => { if (t === 'passwords') load(); });
  load();
}

// ---------- Einstellungen ----------
async function einstellungen() {
  document.title = 'Einstellungen';
  const s = info.settings, top = scrollY;
  const row = (title, sub, ...ctl) => h('div', {}, h('div.grow', {}, title, sub ? h('small', {}, sub) : null), ctl);
  const sw = (key, title, sub) => row(title, sub, h('input.switch', { type: 'checkbox', checked: s[key], 'aria-label': title, onchange: (e) => call('set', key, e.target.checked) }));
  const seg = (key, title, opts, sub) => row(title, sub, h('div.seg', {}, opts.map(([v, l]) => h('button' + (s[key] === v ? '.on' : ''), { onclick: () => call('set', key, v) }, l))));
  const group = (cap, ...rows) => [h('div.cap', {}, cap), h('div.group', {}, rows.flat())];
  const perms = await call('permissions');
  const gone = (label, sub, fn) => row(label, sub, ib('close', 'Entfernen', async () => { await fn(); refresh(); }));
  const upd = h('button.btn', { onclick: async () => {
    upd.textContent = 'Suche …'; const r = await call('checkUpdate');
    if (r.state === 'neu') { upd.textContent = `Version ${r.version} laden`; upd.onclick = () => call('openUpdate'); upd.classList.add('main'); } else upd.textContent = r.state === 'aktuell' ? 'Aktuell' : 'Nicht erreichbar';
  } }, 'Nach neuer Version suchen');
  app.replaceChildren(h('div.wrap', {}, head('Einstellungen'),
    group('Aussehen', seg('theme', 'Farben', [['system', 'Wie System'], ['hell', 'Hell'], ['dunkel', 'Dunkel']]), seg('homeMode', 'Startseite', [['panik', 'Panik'], ['serioes', 'Seriös']], 'Panik: mit kleinen Späßen'), sw('bookmarksBar', 'Lesezeichenleiste')),
    group('Start und Suche', seg('startup', 'Beim Öffnen', [['restore', 'Letzte Tabs'], ['start', 'Startseite']]),
      row('Suchmaschine', '', h('select.pick', { onchange: (e) => call('set', 'engine', e.target.value) }, info.engines.map((e) => h('option', { value: e.id, selected: e.id === s.engine }, e.name)))),
      sw('suggest', 'Suchvorschläge', 'Schickt beim Tippen Buchstaben an die Suchmaschine. Nie im privaten Fenster.'),
      row('Standardbrowser', info.isDefault ? 'Browse42 öffnet deine Links.' : '', info.isDefault ? null : h('button.btn', { onclick: async () => { await call('makeDefault'); setTimeout(refresh, 1500); } }, 'Zum Standard machen'))),
    group('Schutz', sw('adblock', 'Werbung und Tracker blockieren'), s.adblockOff.map((x) => gone(x, 'Schutz hier aus', () => call('removeException', 'adblockOff', x))), perms.map((p) => gone(p.origin.replace(/^https?:\/\//, ''), `${p.allow ? 'Darf' : 'Darf nicht'}: ${p.label}`, () => call('removePermission', p.origin, p.kind))),
      row('Browserdaten', 'Verlauf, Cookies und Zwischenspeicher', h('button.btn', { onclick: clearData }, 'Löschen …'))),
    group('Passwörter', sw('savePasswords', 'Passwörter merken', 'Verschlüsselt auf diesem Computer.'), row('Gespeicherte Passwörter', '', h('button.btn', { onclick: () => call('page', 'passwoerter') }, 'Öffnen')), s.neverSave.map((x) => gone(x.replace(/^https?:\/\//, ''), 'Hier nie fragen', () => call('removeException', 'neverSave', x)))),
    group('Downloads', row('Ordner', info.downloadDir, h('button.btn', { onclick: () => call('chooseDir') }, 'Ändern …')), sw('askDownload', 'Jedes Mal fragen, wohin')),
    group('Über', row(`Browse42 ${info.version}`, `Chromium ${info.chromium}`, upd))));
  scrollTo(0, top);
}
async function refresh() {
  info = await call('info');
  document.documentElement.classList.toggle('dark', info.dark);
  ({ start, verlauf, lesezeichen, downloads, passwoerter, einstellungen }[page] || (() => app.replaceChildren(empty('Diese Seite gibt es nicht.'))))();
}
matchMedia('(prefers-color-scheme: dark)').addEventListener('change', (e) => document.documentElement.classList.toggle('dark', e.matches));
document.documentElement.classList.toggle('dark', matchMedia('(prefers-color-scheme: dark)').matches);
window.b42.on('changed', (t) => { if (t === 'settings' && ['einstellungen', 'start'].includes(page)) refresh(); });
refresh();
