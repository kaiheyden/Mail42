'use strict';
// Was die eigenen Seiten (Startseite, Verlauf, Einstellungen …) dürfen. Jeder Aufruf kommt geprüft aus main.js.
const fs = require('node:fs');
const { app, dialog, clipboard, safeStorage, net } = require('electron');
const { check: passwordCheck } = require('./password-check');
const { SPACES } = require('./window');
const { ENGINES, isWeb, prettyUrl, resolveInput } = require('./urls');

const str = (v, max = 4000) => String(v ?? '').slice(0, max);

function pageApi(b, { chromeProfiles, parseChromeBookmarks, parseBookmarksHtml, parsePasswordCsv, PERMISSIONS }) {
  const unlock = (why) => b.unlock(why);
  const cleanUrl = (u) => { const r = resolveInput(str(u), b.store.get('engine')); return r && !r.search && isWeb(r.url) ? r.url : null; };
  const importMarks = (items) => { const n = b.store.importBookmarks(items); b.bookmarksChanged(); return { added: n, total: items.length }; };

  return {
    info: (t) => ({ settings: b.store.settings(), engines: Object.entries(ENGINES).map(([id, e]) => ({ id, name: e.name })), dark: b.isDark(), isPrivate: t.win.isPrivate, version: app.getVersion(), chromium: process.versions.chrome, mac: process.platform === 'darwin', isDefault: app.isDefaultProtocolClient('https'), passwords: b.passwords.available(), downloadDir: b.store.get('downloadDir') || app.getPath('downloads') }),
    set: async (_t, key, value) => {
      if (key === 'lockFill' && !value && !(await b.unlock('Schutz ausschalten', true))) return b.notifyPages('settings');
      if (['tiles', 'adblockOff', 'neverSave', 'downloadDir', 'reader', 'mailSpaces'].includes(key)) return;
      b.store.set(key, value);
      if (key === 'theme') b.applyTheme();
      if (key === 'bookmarksBar') { b.bookmarksChanged(); b.buildMenu(); }
      b.windows.forEach((w) => w.push()); b.notifyPages('settings');
    },
    open: (t, url, newTab) => { if (!isWeb(url)) return; if (newTab) t.win.addTab({ url }, { background: true, after: t }); else t.load(url); },
    search: (t, text) => t.win.go(str(text)),
    page: (t, name) => { if (/^[a-z]+$/.test(name)) t.load(`browse42://${name}/`); },

    think: (t) => t.win.panel.toggle(true),

    // Startseite
    tiles: () => b.store.get('tiles').map((x) => ({ ...x, icon: b.store.icon(x.url), pretty: prettyUrl(x.url) })),
    saveTile: (_t, index, title, url) => {
      const u = cleanUrl(url); if (!u) return false;
      const list = [...b.store.get('tiles')], tile = { title: str(title, 60).trim() || prettyUrl(u), url: u };
      if (index == null) list.push(tile); else list[index] = tile;
      b.store.set('tiles', list.slice(0, 24)); return true;
    },
    removeTile: (_t, index) => b.store.set('tiles', b.store.get('tiles').filter((_x, i) => i !== index)),
    moveTile: (_t, from, to) => { const l = [...b.store.get('tiles')]; if (!l[from]) return; const [x] = l.splice(from, 1); l.splice(to, 0, x); b.store.set('tiles', l); },

    // Verlauf
    history: (_t, q, before) => b.store.history(str(q, 200), before),
    deleteVisit: (_t, id) => b.store.deleteVisit(id),
    clear: async (t, { history, cookies, cache, hours }) => {
      if (history) { b.store.clearHistory(hours ? Date.now() - hours * 36e5 : 0); if (!hours) b.store.clearDownloads(); }
      for (const s of t.win.isPrivate ? [b.sessionFor(true)] : SPACES.map((x) => b.sessionFor(false, x.id))) { if (cookies) await s.clearStorageData(); if (cache) await s.clearCache(); }
      b.bm = null; b.windows.forEach((w) => w.push());
    },

    // Lesezeichen
    bookmarks: () => b.store.bookmarks().map((x) => ({ ...x, pretty: prettyUrl(x.url) })),
    updateBookmark: (_t, id, v) => { const url = cleanUrl(v.url); if (!url) return false; b.store.updateBookmark(id, { url, title: str(v.title, 300) || url, folder: str(v.folder, 80).trim() }); b.bookmarksChanged(); return true; },
    removeBookmark: (_t, id) => { b.store.removeBookmark(id); b.bookmarksChanged(); },
    moveBookmark: (_t, id, before) => { b.store.moveBookmark(id, before); b.bookmarksChanged(); },
    importSources: () => chromeProfiles().map((p) => p.name),
    importFrom: (_t, i) => { const p = chromeProfiles()[i]; if (!p) return null; try { return importMarks(parseChromeBookmarks(fs.readFileSync(p.file, 'utf8'))); } catch { return null; } },
    importFile: async (t) => {
      const r = await dialog.showOpenDialog(t.win.win, { filters: [{ name: 'Lesezeichen', extensions: ['html', 'htm'] }], properties: ['openFile'] });
      return r.canceled ? null : importMarks(parseBookmarksHtml(fs.readFileSync(r.filePaths[0], 'utf8')));
    },

    // Downloads
    downloads: (t) => b.downloads.all(t.win.isPrivate),
    downloadAction: (t, id, what) => b.downloads.action(t.win, id, what),
    clearDownloads: (t) => b.downloads.clear(t.win.isPrivate),
    chooseDir: async (t) => { const r = await dialog.showOpenDialog(t.win.win, { properties: ['openDirectory', 'createDirectory'], defaultPath: b.store.get('downloadDir') || app.getPath('downloads') }); if (!r.canceled) b.store.set('downloadDir', r.filePaths[0]); b.notifyPages('settings'); },

    // Passwörter
    passwords: () => b.passwords.list(),
    reveal: async (_t, id) => ((await unlock('Passwort anzeigen')) ? b.passwords.reveal(id) : null),
    checkPasswords: async () => {
      if (!(await unlock('Passwörter prüfen'))) return null;
      return passwordCheck(b.passwords.list().map((e) => b.passwords.reveal(e.id)), async (p) => { const r = await net.fetch('https://api.pwnedpasswords.com/range/' + p, { credentials: 'omit', headers: { 'Add-Padding': 'true' }, signal: AbortSignal.timeout(10000) }); if (!r.ok) throw new Error(r.status); return r.text(); });
    },
    copyPassword: async (t, id) => {
      if (!(await unlock('Passwort kopieren'))) return;
      const p = b.passwords.reveal(id); if (!p) return;
      clipboard.writeText(p.password); t.win.toast('Passwort kopiert');
      setTimeout(() => { if (clipboard.readText() === p.password) clipboard.clear(); }, 60000);
    },
    copyText: (t, text) => { clipboard.writeText(str(text)); t.win.toast('Kopiert'); },
    savePassword: (_t, id, v) => {
      const url = cleanUrl(v.url); if (!url || !v.password) return false;
      b.store.tx(() => {
        if (id) b.passwords.remove(id);
        b.passwords.save({ origin: new URL(url).origin, username: str(v.username, 300), password: str(v.password, 1000), note: str(v.note) || undefined });
      });
      return true;
    },
    removePassword: (_t, id) => b.passwords.remove(id),
    importPasswords: async (t) => {
      if (!b.passwords.available()) return { error: 'Der sichere Speicher des Systems ist nicht verfügbar.' };
      const r = await dialog.showOpenDialog(t.win.win, { title: 'Exportdatei aus dem Google Passwortmanager', filters: [{ name: 'CSV', extensions: ['csv'] }], properties: ['openFile'] });
      if (r.canceled) return null;
      const file = r.filePaths[0], parsed = parsePasswordCsv(fs.readFileSync(file, 'utf8'));
      if (!parsed.valid) return { error: 'Das ist keine Passwort-Datei von Google.' };
      const added = b.passwords.import(parsed.entries);
      // Die Exportdatei enthält alle Passwörter im Klartext, deshalb gleich zum Löschen anbieten.
      const d = await dialog.showMessageBox(t.win.win, { type: 'warning', buttons: ['Datei löschen', 'Behalten'], defaultId: 0, cancelId: 1, message: `${added} Passwörter übernommen`, detail: 'In der Exportdatei stehen alle Passwörter offen lesbar. Soll sie jetzt gelöscht werden?' });
      if (d.response === 0) fs.rmSync(file, { force: true });
      return { added, skipped: parsed.skipped, deleted: d.response === 0 };
    },

    // Geräte
    sync: () => b.sync.status(),
    syncSetup: async (_t, v) => { if (!safeStorage.isEncryptionAvailable()) return { error: 'Der sichere Speicher des Systems ist nicht verfügbar.' }; return b.sync.setup({ mail: str(v.mail, 200), pass: str(v.pass, 500), host: str(v.host, 200), port: Number(v.port) || 993, code: str(v.code, 60) }); },
    syncLeave: () => b.sync.leave(),
    syncNow: () => b.sync.now(),
    syncName: (_t, name) => { b.store.setRaw('sync.name', str(name, 60).trim() || undefined); b.sync.now(); b.notifyPages('sync'); },

    // Einstellungen
    permissions: () => b.store.permissions().map((p) => ({ ...p, label: PERMISSIONS[p.kind] || p.kind })),
    removePermission: (_t, origin, kind) => b.store.removePermission(origin, kind),
    mailSpace: (_t, account, space) => {
      const m = { ...b.store.get('mailSpaces') }; if (!Object.hasOwn(m, account)) return;
      if (['privat', 'klug'].includes(space)) m[account] = space; else delete m[account];
      b.store.set('mailSpaces', m); b.notifyPages('settings');
    },
    removeException: (_t, list, value) => { if (['adblockOff', 'neverSave'].includes(list)) b.store.set(list, b.store.get(list).filter((x) => x !== value)); },
    makeDefault: () => {
      if (process.platform === 'win32') { require('electron').shell.openExternal('ms-settings:defaultapps'); return; }
      app.setAsDefaultProtocolClient('http'); app.setAsDefaultProtocolClient('https');
    },
    checkUpdate: () => b.checkUpdate(true),
    openUpdate: () => b.openUpdate(),
    secure: () => safeStorage.isEncryptionAvailable(),
  };
}

module.exports = { pageApi };
