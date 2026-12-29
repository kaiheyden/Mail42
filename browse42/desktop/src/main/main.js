'use strict';
const path = require('node:path');
const fs = require('node:fs');
const { app, session, protocol, ipcMain, nativeTheme, Menu, shell, dialog, safeStorage, systemPreferences, net, clipboard, desktopCapturer, nativeImage, powerMonitor } = require('electron');
const mailLink = require('./mail-link');
const { Store } = require('./store');
const { Sync } = require('./sync');
const { Thought } = require('./thought');
const lesen = require('./lesen');
const { Win, MAC } = require('./window');
const { AdBlock } = require('./adblock');
const { Downloads } = require('./downloads');
const { Passwords } = require('./passwords');
const { PasswordFlow } = require('./password-flow');
const { parsePasswordCsv } = require('./csv');
const { parseBookmarksHtml, parseChromeBookmarks, chromeProfiles } = require('./bookmarks-import');
const { ENGINES, isWeb, isInternal, hostOf, siteOf } = require('./urls');

const UI = path.join(__dirname, '../ui');
const RELEASE = 'https://github.com/kaiheyden/Mail42/releases/download/testversion-browse42-desktop/';
const arg = (name) => process.argv.find((a) => a.startsWith(`--${name}=`))?.slice(name.length + 3);

if (arg('data-dir')) app.setPath('userData', path.resolve(arg('data-dir')));
app.setName('Browse42');
protocol.registerSchemesAsPrivileged([{ scheme: 'browse42', privileges: { standard: true, secure: true } }]);
// Ohne die Zusätze „Electron“ und „Browse42“ in der Kennung: Viele Seiten sperren sonst aus oder zeigen eine alte Fassung.
app.userAgentFallback = app.userAgentFallback.replace(/ (Electron|browse42|Browse42)\/\S+/g, '');

const passkeys = require('./passkeys');
const PERMISSIONS = { camera: 'die Kamera', microphone: 'das Mikrofon', 'camera+microphone': 'Kamera und Mikrofon', geolocation: 'deinen Standort', notifications: 'Mitteilungen', 'clipboard-read': 'die Zwischenablage', midi: 'MIDI-Geräte', midiSysex: 'MIDI-Geräte', 'idle-detection': 'deine Anwesenheit', 'storage-access': 'Cookies von anderen Seiten', 'window-management': 'deine Bildschirme' };
const ALLOW = new Set(['fullscreen', 'pointerLock', 'clipboard-sanitized-write', 'keyboardLock', 'mediaKeySystem', 'speaker-selection']);

const READ_KEY = MAC ? 'Cmd+Alt+R' : 'F9';
class Browser {
  constructor() {
    this.windows = []; this.lastWindow = null; this.uiByWc = new Map(); this.tabsByWc = new Map(); this.sessions = new Map(); this.certExceptions = new Map(); this.closedWindows = [];
  }
  start() {
    const dir = app.getPath('userData');
    fs.mkdirSync(dir, { recursive: true });
    this.store = new Store(path.join(dir, 'browse42.db'));
    if (process.env.BROWSE42_TEST && process.platform === 'linux') safeStorage.setUsePlainTextEncryption(true);
    this.passwords = new Passwords(this.store, safeStorage);
    this.passwordFlow = new PasswordFlow(this);
    this.downloads = new Downloads(this);
    this.sync = new Sync(this.store, safeStorage, {
      tabs: () => this.windows.filter((w) => !w.isPrivate && !w.dead).flatMap((w) => w.allTabs().map((t) => ({ url: t.url, title: t.title }))),
      opened: ({ url, from }) => { const w = this.windows.find((x) => !x.isPrivate && x === this.lastWindow) || this.windows.find((x) => !x.isPrivate && !x.dead) || this.openWindow(); w.addTab({ url }); w.win.show(); w.toast(`Von ${from} geschickt`); },
      changed: () => this.notifyPages('sync'),
    }, process.env.BROWSE42_TEST ? { tlsOptions: { rejectUnauthorized: false } } : {});
    this.store.onVisit = (u, a) => this.sync.visit(u, a); this.store.onRemoved = (u, a) => this.sync.removed(u, a); this.store.onCleared = (s) => this.sync.cleared(s);
    this.thought = new Thought(this.store, safeStorage, { fetch: (u, o) => net.fetch(u instanceof URL ? u.href : u, { ...o, credentials: 'omit' }), urls: process.env.BROWSE42_TEST && process.env.BROWSE42_AI ? JSON.parse(process.env.BROWSE42_AI) : {} });
    this.adblock = new AdBlock({ file: path.join(dir, 'filter.bin'), isOn: (site) => this.store.get('adblock') && !this.store.get('adblockOff').includes(site), tabFor: (id) => this.tabsByWc.get(id) });
    passkeys.setup();
    this.applyTheme();
    this.ipc();
    if (MAC) app.dock?.setIcon(nativeImage.createFromPath(path.join(UI, 'icon.png')));
    this.adblock.load().then(() => this.windows.forEach((w) => w.push()));
    nativeTheme.on('updated', () => this.themeChanged());
    const urls = this.argUrls(process.argv.slice(app.isPackaged ? 1 : 2)).concat(this.earlyUrls || []);
    this.restore(urls.filter((u) => !mailLink.isMailLink(u))); this.openLinks(urls.filter(mailLink.isMailLink));
    this.buildMenu();
    for (const e of ['lock-screen', 'suspend']) powerMonitor.on(e, () => { this.unlockedUntil = 0; });
    this.sync.start(); powerMonitor.on('resume', () => { this.sync.stop(); this.sync.start(); });
    if (app.isPackaged && !process.env.BROWSE42_TEST) { setTimeout(() => this.checkUpdate(), 15000); setInterval(() => this.checkUpdate(), 6 * 36e5); }
  }
  /** Passwörter nur nach Touch ID oder Mac-Passwort. Gilt fünf Minuten, höchstens bis der Bildschirm sperrt. */
  async unlock(why, now = false) {
    if (!MAC || (!now && Date.now() < (this.unlockedUntil || 0)) || !systemPreferences.canPromptTouchID()) return true;
    try { await systemPreferences.promptTouchID(why); this.unlockedUntil = Date.now() + 300000; return true; } catch { return false; }
  }
  get running() { return !!this.store; }
  current() { return this.windows.includes(this.lastWindow) ? this.lastWindow : this.windows[this.windows.length - 1] ?? null; }
  argUrls(argv) { return argv.filter((a) => /^(https?|file|browse42-mail):/i.test(a) || (/\.(html?|pdf|svg)$/i.test(a) && fs.existsSync(a))).map((a) => (/^\w+:/.test(a) && !/^[a-z]:\\/i.test(a) ? a : require('node:url').pathToFileURL(path.resolve(a)).href)); }

  // ---------- Sitzungen ----------
  /** Eigene Cookies und Anmeldungen je Arbeitsbereich. „Privat“ ist der Speicher, den es schon immer gab. */
  sessionFor(isPrivate, space = 'privat') {
    const key = isPrivate ? 'privat' : space === 'privat' ? '' : 'raum-' + space;
    if (this.sessions.has(key)) return this.sessions.get(key);
    const s = isPrivate ? session.fromPartition('privat-' + Date.now()) : key ? session.fromPartition('persist:' + key) : session.defaultSession;
    this.sessions.set(key, s);
    s.protocol.handle('browse42', (req) => this.serve(req, isPrivate));
    this.adblock.attach(s);
    this.downloads.attach(s, isPrivate);
    if (!MAC) try { s.setSpellCheckerLanguages(['de', 'en-US']); } catch { /* Sprache fehlt */ }
    s.setPermissionCheckHandler((_wc, kind, origin, details) => {
      if (ALLOW.has(kind)) return true;
      const o = this.originOf(details?.securityOrigin || origin || details?.requestingUrl);
      if (kind === 'media') return this.allowed(o, details?.mediaType === 'video' ? 'camera' : 'microphone', isPrivate);
      return this.allowed(o, kind, isPrivate);
    });
    s.on('select-webauthn-account', (_e, d, cb) => passkeys.choose(d, this.current()?.win).then(cb, () => cb()));
    s.setPermissionRequestHandler((wc, kind, cb, details) => this.permission(wc, kind, details, isPrivate).then(cb, () => cb(false)));
    s.setDisplayMediaRequestHandler((req, cb) => this.shareScreen(req, cb), { useSystemPicker: true });
    return s;
  }
  originOf(url) { try { return new URL(url).origin; } catch { return ''; } }
  allowed(origin, kind, isPrivate) { return !this.quitting && (isPrivate ? this.privatePermissions?.get(origin + kind) : this.store.permission(origin, kind)) === true; }
  async permission(wc, kind, details, isPrivate) {
    if (ALLOW.has(kind)) return true;
    const tab = this.tabsByWc.get(wc?.id);
    const origin = this.originOf(details.securityOrigin || details.requestingUrl);
    if (!tab || !/^https?:/.test(origin)) return false;
    let kinds = [kind];
    if (kind === 'media') { kinds = []; if (details.mediaTypes?.includes('video')) kinds.push('camera'); if (details.mediaTypes?.includes('audio')) kinds.push('microphone'); if (!kinds.length) return false; }
    const label = PERMISSIONS[kinds.join('+')];
    if (!label) return false;
    const system = async () => { if (!MAC) return true; for (const k of kinds) if (k === 'camera' || k === 'microphone') if (!(await systemPreferences.askForMediaAccess(k))) return false; return true; };
    const known = kinds.map((k) => (isPrivate ? this.privatePermissions?.get(origin + k) : this.store.permission(origin, k)));
    if (known.every((k) => k === true)) return system();
    if (known.some((k) => k === false)) return false;
    if (tab !== tab.win.active) return false;
    const r = await tab.win.ask('prompt-perm', { host: hostOf(origin), label, kind: kinds[0] }, { sticky: true, focus: false, tab });
    if (r == null) return false; // weggeklickt: nichts merken, beim nächsten Mal wieder fragen
    for (const k of kinds) { if (isPrivate) (this.privatePermissions ??= new Map()).set(origin + k, r); else this.store.setPermission(origin, k, r); }
    this.notifyPages('settings');
    return r && system();
  }
  async shareScreen(req, cb) {
    const none = () => { try { cb({}); } catch { /* Anfrage abgelehnt */ } };
    try {
      const wc = req.frame && require('electron').webContents.fromFrame(req.frame), tab = this.tabsByWc.get(wc?.id);
      if (!tab || tab !== tab.win.active || !req.userGesture) return none();
      const sources = await desktopCapturer.getSources({ types: ['screen', 'window'], thumbnailSize: { width: 0, height: 0 } });
      let done = false;
      const pick = (s) => { if (!done) { done = true; s ? cb({ video: s }) : none(); } };
      Menu.buildFromTemplate([{ label: `Was darf ${hostOf(this.originOf(req.securityOrigin))} sehen?`, enabled: false }, { type: 'separator' }, ...sources.map((s) => ({ label: s.name.slice(0, 60).replace(/&/g, '&&') || 'Fenster', click: () => pick(s) }))])
        .popup({ window: tab.win.win, callback: () => setTimeout(() => pick(null), 200) });
    } catch { none(); }
  }

  // ---------- Eigene Seiten ----------
  async serve(req, isPrivate) {
    const u = new URL(req.url), name = decodeURIComponent(u.pathname).replace(/^\/+/, '');
    const file = /\.(css|js|ttf|png|svg|html)$/.test(name) ? path.basename(name) : 'page.html';
    const dir = file.endsWith('.ttf') ? path.join(UI, 'fonts') : UI;
    if (file.endsWith('.html') && u.hostname !== 'ui' && file !== 'page.html') return new Response('', { status: 404 });
    try {
      const body = await fs.promises.readFile(path.join(dir, file));
      const type = { css: 'text/css', js: 'text/javascript', ttf: 'font/ttf', png: 'image/png', svg: 'image/svg+xml', html: 'text/html' }[file.split('.').pop()];
      return new Response(body, { headers: { 'content-type': type + (/^text/.test(type) ? '; charset=utf-8' : ''), 'cache-control': 'no-store', 'content-security-policy': "default-src 'none'; script-src browse42:; style-src browse42: 'unsafe-inline'; img-src browse42: data:; media-src blob:; font-src browse42:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'", 'x-content-type-options': 'nosniff' } });
    } catch { return new Response('Nicht gefunden' + (isPrivate ? '' : ''), { status: 404 }); }
  }
  notifyPages(topic) { for (const t of this.tabsByWc.values()) if (isInternal(t.url)) t.wc?.send('page:changed', topic); }

  // ---------- Aussehen ----------
  applyTheme() { nativeTheme.themeSource = { hell: 'light', dunkel: 'dark' }[this.store.get('theme')] || 'system'; }
  isDark() { return nativeTheme.shouldUseDarkColors; }
  pageColor() { return this.isDark() ? '#000000' : '#FAFAF9'; }
  themeChanged() { for (const t of this.tabsByWc.values()) if (isInternal(t.url)) t.view?.setBackgroundColor(this.pageColor()); this.windows.forEach((w) => w.push()); }

  // ---------- Fenster und Sitzung ----------
  openWindow({ isPrivate = false, urls = null, tabs = null, active = 0, bounds = null, space = 'privat', actives = {} } = {}) {
    const w = new Win(this, { isPrivate, bounds, space });
    this.windows.push(w); this.lastWindow = w;
    if (tabs?.length) {
      const rooms = {}, list = tabs.map((t) => { const id = t.space || 'privat'; return w.addTabSleeping(t, id === w.space ? w.tabs : (rooms[id] ??= [])); });
      for (const [id, all] of Object.entries(rooms)) w.parked[id] = { tabs: all, active: all.includes(list[actives[id]]) ? list[actives[id]] : all[0], closedTabs: [] };
      if (!w.tabs.length) w.newTab(); else w.select(w.tabs.includes(list[active]) ? list[active] : w.tabs[0]);
    } else if (!urls) w.newTab();
    else urls.forEach((url) => w.addTab({ url }));
    return w;
  }
  /** Adressen von außen. Links aus Mail42 kommen in den Bereich, der zum Mailkonto gehört. */
  openLinks(links) {
    const web = links.filter((l) => !mailLink.isMailLink(l)); if (web.length) this.openUrls(web);
    for (const m of links.map(mailLink.parse)) {
      if (!m) continue;
      const known = this.store.get('mailSpaces'), space = known[m.account] ?? mailLink.guess(m.account);
      this.openUrls([m.url], m.account ? space : undefined);
      if (!m.account || known[m.account] || Object.keys(known).length >= 20) continue;
      this.store.set('mailSpaces', { ...known, [m.account]: space }); this.notifyPages('settings');
      this.lastWindow?.toast(`Links aus ${m.account} öffnen in „${space === 'klug' ? 'Klug' : 'Privat'}“. Ändern: Einstellungen`);
    }
  }
  openUrls(urls, space) {
    const w = this.windows.filter((x) => !x.isPrivate).includes(this.lastWindow) ? this.lastWindow : this.windows.find((x) => !x.isPrivate);
    if (!w) return this.openWindow({ urls: urls.length ? urls : null, space });
    this.lastWindow = w;
    if (space && space !== w.space) urls.forEach((url) => w.switchSpace(space, url)); else urls.forEach((url) => (w.active?.url.startsWith('browse42://start') ? w.active.load(url) : w.addTab({ url })));
    if (w.win.isMinimized()) w.win.restore();
    w.win.show(); w.win.focus();
  }
  windowClosed(w) {
    const i = this.windows.indexOf(w); if (i >= 0) this.windows.splice(i, 1);
    for (const [k, v] of this.uiByWc) if (v === w) this.uiByWc.delete(k);
    if (w.isPrivate && !this.windows.some((x) => x.isPrivate)) {
      this.downloads.dropPrivate(); this.privatePermissions = null;
      const s = this.sessions.get('privat'); this.sessions.delete('privat');
      s?.clearStorageData().catch(() => {}); s?.clearCache().catch(() => {});
    }
    if (!w.isPrivate && w.lastSnap?.tabs.length) this.closedWindows.push(w.lastSnap);
    this.buildMenu();
  }
  reopenWindow() { const s = this.closedWindows.pop(); if (s) this.openWindow(s); }
  snapshot(w) {
    const tabs = w.allTabs().filter((t) => isWeb(t.url) || isInternal(t.url));
    return { bounds: { ...w.win.getNormalBounds(), maximized: w.win.isMaximized() }, space: w.space, actives: Object.fromEntries(Object.entries(w.parked).map(([k, p]) => [k, tabs.indexOf(p.active)])), active: Math.max(0, tabs.indexOf(w.active)), tabs: tabs.map((t) => t.snapshot()) };
  }
  saveSoon() { this.saveTimer ??= setTimeout(() => { this.saveTimer = null; this.saveSession(); }, 1500); }
  saveSession() {
    clearTimeout(this.saveTimer); this.saveTimer = null; if (this.quitting) return;
    const open = this.windows.filter((w) => !w.isPrivate && !w.dead && w.allTabs().length);
    for (const w of open) w.lastSnap = this.snapshot(w);
    this.sync.tabsChanged();
    // Das letzte Fenster, das gerade schließt, bleibt für den nächsten Start gemerkt.
    if (open.length) this.store.setRaw('session', open.filter((w) => !w.closing || open.length === 1).map((w) => w.lastSnap));
  }
  restore(urls) {
    const saved = this.store.raw('session') || [];
    const mode = this.store.get('startup');
    if (mode === 'restore') for (const s of saved) if (s.tabs?.length) this.openWindow(s);
    if (!this.windows.length) {
      const pinned = mode === 'start' ? saved.flatMap((s) => s.tabs || []).filter((t) => t.pinned) : [];
      if (pinned.length) { const w = this.openWindow({ tabs: pinned, bounds: saved[0]?.bounds }); if (!urls.length) w.newTab(); } else return this.openWindow({ urls: urls.length ? urls : null, bounds: saved[0]?.bounds });
    }
    if (urls.length) this.openUrls(urls);
  }

  // ---------- Schild und Seiteninfo ----------
  /** Cookie-Banner ablehnen? Eine Ausnahme beim Werbeschutz gilt auch hier. */
  cookiesOff(url) { return this.store.get('cookieBanner') && !this.store.get('adblockOff').includes(siteOf(url)); }
  shieldOn(url) { return this.store.get('adblock') && !this.store.get('adblockOff').includes(siteOf(url)); }
  async siteInfo(w) {
    const t = w.active; if (!t || !isWeb(t.url)) return;
    const origin = this.originOf(t.url), site = siteOf(t.url);
    const perms = w.isPrivate ? [] : this.store.permissions().filter((p) => p.origin === origin).map((p) => ({ kind: p.kind, label: PERMISSIONS[p.kind] || p.kind, allow: !!p.allow }));
    const cookies = await w.session.cookies.get({ url: t.url }).catch(() => []);
    const r = await w.ask('site', { host: hostOf(t.url), site, secure: t.state().secure, exception: this.certExceptions.has(hostOf(t.url)), shield: this.shieldOn(t.url), shieldAll: this.store.get('adblock'), blocked: t.blocked, banner: t.banner, perms, cookies: cookies.length }, { anchor: 'left' });
    if (!r) return;
    if (r.shield != null) {
      const off = this.store.get('adblockOff').filter((s) => s !== site);
      this.store.set('adblockOff', r.shield ? off : [...off, site]);
      if (r.shield && !this.store.get('adblock')) this.store.set('adblock', true);
      t.reload(); this.notifyPages('settings');
    }
    if (r.forget) { this.store.removePermission(origin, r.forget); t.reload(); }
    if (r.cookies) {
      await w.session.clearStorageData({ origin });
      for (const c of await w.session.cookies.get({ url: t.url })) await w.session.cookies.remove(t.url, c.name).catch(() => {});
      t.reload(); w.toast('Daten dieser Seite gelöscht');
    }
  }
  showErrorPage(tab, code, text, url) {
    const offline = code === -106, cert = code <= -200 && code > -300, dns = code === -105 || code === -137;
    const title = offline ? 'Kein Internet' : dns ? 'Diese Adresse gibt es nicht' : cert ? 'Verbindung nicht sicher' : code === -118 || code === -7 ? 'Die Seite antwortet nicht' : 'Seite nicht erreichbar';
    const hint = offline ? 'Prüfe WLAN oder Netzwerkkabel.' : dns ? 'Vielleicht ein Tippfehler?' : cert ? 'Das Zertifikat der Seite ist ungültig. Jemand könnte mitlesen.' : 'Vielleicht klappt es in einem Moment wieder.';
    const css = 'html{background:#FAFAF9;color:#1C1C1A;font:15px/1.5 Inter,-apple-system,"Segoe UI",sans-serif}body{margin:0;min-height:100vh;display:grid;place-items:center;text-align:center}h1{font-size:26px;letter-spacing:-.02em;margin:0 0 6px;font-weight:600}p{margin:0;color:#6E6E69}small{display:block;margin-top:14px;color:#757570;font-size:12px}button{margin-top:26px;font:inherit;font-weight:500;border:0;border-radius:20px;padding:9px 22px;background:#1C1C1A;color:#fff}b{display:block;font-size:64px;letter-spacing:-.05em;margin-bottom:12px;opacity:.12}' + (this.isDark() ? 'html{background:#000;color:#F2F2EF}p{color:#A3A39E}small{color:#8F8F8A}button{background:#F2F2EF;color:#000}' : '');
    const js = `document.title=${JSON.stringify(title)};document.documentElement.innerHTML='<head><style></style></head><body><main><b></b><h1></h1><p></p><small></small><button></button></main></body>';
      const [s,b,h,p,m,k]=['style','b','h1','p','small','button'].map(x=>document.querySelector(x));
      s.textContent=${JSON.stringify(css)};b.textContent='42';h.textContent=${JSON.stringify(title)};p.textContent=${JSON.stringify(hint)};m.textContent=${JSON.stringify(`${hostOf(url)}  ·  ${text || code}`)};k.textContent='Nochmal versuchen';k.onclick=()=>location.reload();0`;
    const wc = tab.wc;
    const go = () => { if (tab.failed && tab.wc === wc && !wc.isDestroyed()) wc.executeJavaScript(js).catch(() => {}); };
    wc.once('dom-ready', go); setTimeout(go, 150);
  }
  async certificateError(wc, url, error, cert) {
    const host = hostOf(url);
    if (this.certExceptions.get(host) === cert.fingerprint) return true;
    const tab = this.tabsByWc.get(wc.id);
    if (!tab || tab !== tab.win.active || hostOf(tab.pendingUrl || tab.url) !== host) return false;
    const r = await tab.win.ask('cert', { host, error: error.replace('net::', ''), issuer: cert.issuerName || '' }, { sticky: true, tab });
    if (r !== true) return false;
    this.certExceptions.set(host, cert.fingerprint);
    return true;
  }
  async openExternal(tab, url) {
    const scheme = /^([a-z][a-z0-9+.-]*):/i.exec(url)?.[1].toLowerCase();
    if (!scheme || ['javascript', 'file', 'data', 'vbscript', 'ms-msdt', 'search-ms', 'shell', 'browse42-mail'].includes(scheme) || tab !== tab.win.active) return;
    const handler = app.getApplicationNameForProtocol(scheme + '://');
    const known = { mailto: 'dein Mailprogramm', tel: 'die Telefon-App' }[scheme];
    if (!handler && !known) return tab.win.toast(`Für ${scheme}: ist kein Programm eingerichtet.`);
    const host = hostOf(tab.url);
    const r = await tab.win.ask('external', { host, app: known || handler }, { tab });
    if (r) shell.openExternal(url).catch(() => tab.win.toast('Das Programm lässt sich nicht öffnen.'));
  }

  // ---------- Lesezeichen ----------
  bookmarkList() { return (this.bm ??= this.store.bookmarks()); }
  hasBookmarks() { return this.bookmarkList().length > 0; }
  bookmarksChanged() { this.bm = null; this.windows.forEach((w) => { w.layout(); w.push(); }); this.notifyPages('bookmarks'); }
  barItems() {
    const out = [], folders = new Set();
    for (const b of this.bookmarkList()) {
      if (!b.folder) out.push({ id: b.id, title: b.title, url: b.url, icon: b.icon });
      else if (!folders.has(b.folder)) { folders.add(b.folder); out.push({ folder: b.folder, title: b.folder }); }
    }
    return out.slice(0, 60);
  }
  async toggleBookmark(w) {
    const t = w.active; if (!t || !isWeb(t.url)) return;
    let b = this.store.bookmarkFor(t.url), added = false;
    if (!b) { this.store.addBookmark({ url: t.url, title: t.title }); b = this.store.bookmarkFor(t.url); added = true; this.bookmarksChanged(); }
    const r = await w.ask('bookmark', { title: b.title, folder: b.folder, folders: [...new Set(this.bookmarkList().map((x) => x.folder).filter(Boolean))], added }, { anchor: 'right' });
    if (r?.remove) this.store.removeBookmark(b.id);
    else if (r) this.store.updateBookmark(b.id, { url: b.url, title: r.title || b.title, folder: r.folder });
    if (r) this.bookmarksChanged();
  }
  bookmarkEntries(w, list) { return list.map((b) => ({ label: b.title.slice(0, 60).replace(/&/g, '&&') || b.url, click: (_i, _w, e) => w.command('bookmark-open', b.url, e.ctrlKey || e.metaKey) })); }
  folderMenu(w, folder) {
    const list = this.bookmarkList().filter((b) => b.folder === folder);
    Menu.buildFromTemplate([...this.bookmarkEntries(w, list), { type: 'separator' }, { label: 'Alle in Tabs öffnen', click: () => list.slice(0, 40).forEach((b) => w.addTab({ url: b.url }, { background: true, after: w.active })) }]).popup({ window: w.win });
  }
  overflowMenu(w, from) {
    const items = this.barItems().slice(from).map((b) => (b.folder ? { label: b.title.replace(/&/g, '&&'), submenu: this.bookmarkEntries(w, this.bookmarkList().filter((x) => x.folder === b.folder)) } : this.bookmarkEntries(w, [b])[0]));
    if (items.length) Menu.buildFromTemplate(items).popup({ window: w.win });
  }
  bookmarkMenu(w, id) {
    const b = this.bookmarkList().find((x) => x.id === id); if (!b) return;
    Menu.buildFromTemplate([
      { label: 'In neuem Tab öffnen', click: () => w.addTab({ url: b.url }, { background: true, after: w.active }) },
      { label: 'In Inkognito-Fenster öffnen', click: () => this.openWindow({ isPrivate: true, urls: [b.url] }) },
      { label: 'Adresse kopieren', click: () => clipboard.writeText(b.url) }, { type: 'separator' },
      { label: 'Löschen', click: () => { this.store.removeBookmark(id); this.bookmarksChanged(); } },
      { label: 'Lesezeichen verwalten', click: () => w.openInternal('lesezeichen') },
    ]).popup({ window: w.win });
  }

  // ---------- Seite als PDF, Mail, Vorschläge ----------
  async savePdf(tab) {
    const name = (tab.title || 'Seite').replace(/[\\/:*?"<>|]/g, '_').slice(0, 80);
    const r = await dialog.showSaveDialog(tab.win.win, { defaultPath: path.join(app.getPath('downloads'), name + '.pdf'), filters: [{ name: 'PDF', extensions: ['pdf'] }] });
    if (r.canceled) return;
    try { await fs.promises.writeFile(r.filePath, await tab.wc.printToPDF({ printBackground: true, preferCSSPageSize: true })); tab.win.toast('Als PDF gesichert'); } catch { tab.win.toast('Das PDF ließ sich nicht sichern.'); }
  }
/** Untermenü „Seite per Mail“. Der Entwurf landet im Postfach und steht damit in Mail42 bereit. */
  mailEntry(w, t) {
    const link = `mailto:?subject=${encodeURIComponent(t?.title || '')}&body=${encodeURIComponent(t?.url || '')}`;
    const put = (pdf) => (this.sync.on ? this.mailDraft(t, pdf) : (w.openInternal('geraete'), w.toast('Dafür brauche ich dein Postfach. Richte hier zuerst den Abgleich ein.')));
    return { label: 'Seite per Mail', enabled: isWeb(t?.url), submenu: [
      { label: 'PDF als Entwurf in Mail42', click: () => put(true) }, { label: 'Link als Entwurf in Mail42', click: () => put(false) }, { type: 'separator' },
      { label: 'Link im Mailprogramm öffnen', click: () => shell.openExternal(link) },
    ] };
  }
  async mailDraft(tab, pdf) {
    const { title, url } = tab;
    try {
      if (pdf) tab.win.toast('PDF wird erstellt …');
      await require('./mail').putDraft(this.sync, { title, url, pdf: pdf ? await tab.wc.printToPDF({ printBackground: true, preferCSSPageSize: true }) : null });
      tab.win.toast('Liegt in Mail42 bei den Entwürfen');
    } catch (e) { tab.win.toast(e.message.length < 90 ? e.message : 'Das PDF ließ sich nicht erstellen.'); }
  }
  async remoteSuggest(engine, q) {
    try {
      const res = await net.fetch(ENGINES[engine].suggest.replace('%s', encodeURIComponent(q)), { credentials: 'omit', signal: AbortSignal.timeout(2500) });
      const buf = Buffer.from(await res.arrayBuffer());
      const latin = /charset=iso-8859-1/i.test(res.headers.get('content-type') || '');
      const data = JSON.parse(buf.toString(latin ? 'latin1' : 'utf8'));
      return Array.isArray(data?.[1]) ? data[1].filter((s) => typeof s === 'string' && s.length < 200) : [];
    } catch { return []; }
  }

  // ---------- Neue Version ----------
  async checkUpdate(manual) {
    try {
      const info = await (await net.fetch(RELEASE + 'version.json', { cache: 'no-store', signal: AbortSignal.timeout(10000) })).json();
      const cmp = (a, b) => { const [x, y] = [a, b].map((v) => v.split('.').map(Number)); for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] - y[i]; return 0; };
      if (/^\d+\.\d+\.\d+$/.test(info.version) && cmp(info.version, app.getVersion()) > 0) {
        this.updateInfo = { version: info.version }; this.windows.forEach((w) => w.push());
        return { state: 'neu', version: info.version };
      }
      return { state: 'aktuell' };
    } catch { return { state: manual ? 'fehler' : 'aktuell' }; }
  }
  openUpdate() { shell.openExternal(RELEASE + (MAC ? `Browse42-${process.arch === 'arm64' ? 'arm64' : 'x64'}.dmg` : 'Browse42-Setup.exe')); }

  // ---------- Verbindung zur Oberfläche ----------
  ipc() {
    ipcMain.handle('ui', (e, name, a, b) => {
      if (!e.senderFrame?.url.startsWith('browse42://ui/')) return;
      return this.uiByWc.get(e.sender.id)?.command(name, a, b);
    });
    const api = require('./page-api').pageApi(this, { chromeProfiles, parseChromeBookmarks, parseBookmarksHtml, parsePasswordCsv, PERMISSIONS });
    ipcMain.handle('page', (e, name, ...args) => {
      const tab = this.tabsByWc.get(e.sender.id);
      if (!tab || e.senderFrame !== e.sender.mainFrame || !isInternal(e.senderFrame.url) || !Object.hasOwn(api, name)) throw new Error('Nicht erlaubt');
      return api[name](tab, ...args);
    });
    ipcMain.on('pw', (e, name, data) => { try { this.passwordFlow.message(e, name, data); } catch (err) { console.warn('Passwortfeld:', err.message); } });
    ipcMain.on('lesen', (e, what, v) => { const t = this.tabsByWc.get(e.sender.id); if (t && e.senderFrame === e.sender.mainFrame) lesen.message(t, what, v); });
    ipcMain.on('swipe', (e, dir) => { const t = this.tabsByWc.get(e.sender.id); if (t && t === t.win.active) dir === 'back' ? t.win.back() : t.win.forward(); });
  }

  // ---------- Menüs ----------
  showMenu(w) {
    const t = w.active, web = isWeb(t?.url), key = MAC ? 'Cmd' : 'Ctrl', z = t?.state().zoom ?? 100;
    const show = (label, accelerator, click, more = {}) => ({ label, accelerator, registerAccelerator: false, click, ...more });
    const [width] = w.win.getContentSize();
    Menu.buildFromTemplate([
      ...(this.updateInfo ? [{ label: `Neue Version ${this.updateInfo.version} laden`, click: () => this.openUpdate() }, { type: 'separator' }] : []),
      show('Neuer Tab', key + '+T', () => w.newTab()),
      show('Neues Fenster', key + '+N', () => this.openWindow()),
      show('Neues Inkognito-Fenster', key + '+Shift+N', () => this.openWindow({ isPrivate: true })),
      { type: 'separator' },
      show('Verlauf', MAC ? 'Cmd+Y' : 'Ctrl+H', () => w.openInternal('verlauf')),
      show('Lesezeichen', MAC ? 'Cmd+Alt+B' : 'Ctrl+Shift+O', () => w.openInternal('lesezeichen')),
      show('Downloads', MAC ? 'Cmd+Shift+J' : 'Ctrl+J', () => w.openInternal('downloads')),
      { label: 'Passwörter', click: () => w.openInternal('passwoerter') },
      { label: 'Tabs von anderen Geräten', click: () => w.openInternal('geraete') },
      { type: 'separator' },
      { label: `Zoom (${z} %)`, submenu: [show('Größer', key + '+Plus', () => t.zoom(1)), show('Kleiner', key + '+-', () => t.zoom(-1)), show('Normal', key + '+0', () => t.zoom(0))] },
      show('Deep Thought', key + '+Shift+D', () => w.panel.toggle(), { type: 'checkbox', checked: w.panel.open }),
      show('Lesemodus', READ_KEY, () => lesen.toggle(t), { type: 'checkbox', checked: !!t?.reading, enabled: !!t?.readable || !!t?.reading }),
      show('In Seite suchen …', key + '+F', () => w.openFind(), { enabled: !!t?.wc }),
      show('Drucken …', key + '+P', () => t.wc.print(), { enabled: web }),
      { label: 'Als PDF sichern …', enabled: web, click: () => this.savePdf(t) },
      show(t?.mate ? 'Nebeneinander beenden' : 'Zwei Seiten nebeneinander', key + '+Shift+S', () => w.toggleSplit()),
      this.mailEntry(w, t),
      this.sendEntry(w, t),
      { type: 'separator' },
      show('Einstellungen', key + '+,', () => w.openInternal('einstellungen')),
    ]).popup({ window: w.win, x: Math.max(0, width - 250), y: TOP_MENU_Y });
  }
  /** Untermenü „An Gerät senden“. Ohne eingerichteten Abgleich führt es zur Einrichtung. */
  sendEntry(w, t) {
    const list = this.sync.devices(), label = 'An Gerät senden';
    if (!this.sync.on || !list.length) return { label: label + ' …', enabled: isWeb(t?.url), click: () => w.openInternal('geraete') };
    return { label, enabled: isWeb(t?.url), submenu: list.map((d) => ({ label: d.name.replace(/&/g, '&&'), click: () => { if (this.sync.send(d.id, t.url, t.title)) w.toast(`Geschickt an ${d.name}`); } })) };
  }
  buildMenu() {
    const w = () => this.current(), t = () => w()?.active;
    const item = (label, accelerator, click, more = {}) => ({ label, accelerator, click, ...more });
    const hidden = (accelerator, click) => ({ label: accelerator, accelerator, click, visible: false, acceleratorWorksWhenHidden: true });
    const back = MAC ? 'Cmd+[' : 'Alt+Left', fwd = MAC ? 'Cmd+]' : 'Alt+Right';
    Menu.setApplicationMenu(Menu.buildFromTemplate([
      ...(MAC ? [{ label: 'Browse42', submenu: [{ role: 'about', label: 'Über Browse42' }, item('Einstellungen …', 'Cmd+,', () => (w() || this.openWindow()).openInternal('einstellungen')), { type: 'separator' }, { role: 'services', label: 'Dienste' }, { type: 'separator' }, { role: 'hide', label: 'Browse42 ausblenden' }, { role: 'hideOthers', label: 'Andere ausblenden' }, { role: 'unhide', label: 'Alle einblenden' }, { type: 'separator' }, { role: 'quit', label: 'Browse42 beenden' }] }] : []),
      { label: 'Ablage', submenu: [
        item('Neuer Tab', 'CmdOrCtrl+T', () => (w() ? w().newTab() : this.openWindow())), item('Neues Fenster', 'CmdOrCtrl+N', () => this.openWindow()), item('Neues Inkognito-Fenster', 'CmdOrCtrl+Shift+N', () => this.openWindow({ isPrivate: true })),
        item('Geschlossenen Tab öffnen', 'CmdOrCtrl+Shift+T', () => (w() ? w().reopen() : this.reopenWindow())), { type: 'separator' },
        item('Adresse eingeben', 'CmdOrCtrl+L', () => w()?.focusAddress()), item('Tab schließen', 'CmdOrCtrl+W', () => w()?.closeTab(t())), item('Fenster schließen', 'CmdOrCtrl+Shift+W', () => w()?.win.close()), { type: 'separator' },
        { label: 'Als PDF sichern …', click: () => t() && this.savePdf(t()) }, { label: 'PDF als Entwurf in Mail42', click: () => isWeb(t()?.url) && (this.sync.on ? this.mailDraft(t(), true) : w().openInternal('geraete')) }, item('Drucken …', 'CmdOrCtrl+P', () => t()?.wc?.print()),
        ...(MAC ? [] : [item('Einstellungen', 'Ctrl+,', () => w()?.openInternal('einstellungen')), { role: 'quit', label: 'Beenden' }]),
      ] },
      { label: 'Bearbeiten', submenu: [{ role: 'undo', label: 'Rückgängig' }, { role: 'redo', label: 'Wiederholen' }, { type: 'separator' }, { role: 'cut', label: 'Ausschneiden' }, { role: 'copy', label: 'Kopieren' }, { role: 'paste', label: 'Einfügen' }, { role: 'pasteAndMatchStyle', label: 'Ohne Formatierung einfügen' }, { role: 'selectAll', label: 'Alles auswählen' }, { type: 'separator' }, item('In Seite suchen …', 'CmdOrCtrl+F', () => w()?.openFind())] },
      { label: 'Darstellung', submenu: [
        item('Deep Thought', 'CmdOrCtrl+Shift+D', () => w()?.panel.toggle()), item('Lesemodus', READ_KEY, () => t() && lesen.toggle(t())), { type: 'separator' },
        item('Neu laden', 'CmdOrCtrl+R', () => t()?.reload()), item('Ohne Zwischenspeicher neu laden', 'CmdOrCtrl+Shift+R', () => t()?.reload(true)), item('Stopp', MAC ? 'Cmd+.' : undefined, () => t()?.wc?.stop()), { type: 'separator' },
        item('Größer', 'CmdOrCtrl+Plus', () => t()?.zoom(1)), item('Kleiner', 'CmdOrCtrl+-', () => t()?.zoom(-1)), item('Originalgröße', 'CmdOrCtrl+0', () => t()?.zoom(0)), { type: 'separator' },
        { label: 'Lesezeichenleiste', type: 'checkbox', checked: this.store.get('bookmarksBar'), accelerator: 'CmdOrCtrl+Shift+B', click: () => { this.store.set('bookmarksBar', !this.store.get('bookmarksBar')); this.bookmarksChanged(); this.buildMenu(); } },
        { role: 'togglefullscreen', label: 'Vollbild' }, item('Entwicklerwerkzeuge', MAC ? 'Cmd+Alt+I' : 'Ctrl+Shift+I', () => t()?.wc?.toggleDevTools()),
        hidden('CmdOrCtrl+=', () => t()?.zoom(1)), ...(MAC ? [] : [hidden('F5', () => t()?.reload()), hidden('F6', () => w()?.focusAddress()), hidden('F12', () => t()?.wc?.toggleDevTools()), hidden('F3', () => w()?.openFind())]),
      ] },
      { label: 'Verlauf', submenu: [item('Zurück', back, () => w()?.back()), item('Vor', fwd, () => w()?.forward()), item('Startseite', MAC ? 'Cmd+Shift+H' : 'Alt+Home', () => t()?.load('browse42://start/')), { type: 'separator' }, item('Verlauf anzeigen', MAC ? 'Cmd+Y' : 'Ctrl+H', () => w()?.openInternal('verlauf')), item('Downloads', MAC ? 'Cmd+Shift+J' : 'Ctrl+J', () => w()?.openInternal('downloads')), item('Browserdaten löschen …', 'CmdOrCtrl+Shift+Backspace', () => w()?.openInternal('einstellungen'))] },
      { label: 'Lesezeichen', submenu: [item('Seite merken', 'CmdOrCtrl+D', () => w() && this.toggleBookmark(w())), item('Lesezeichen verwalten', MAC ? 'Cmd+Alt+B' : 'Ctrl+Shift+O', () => w()?.openInternal('lesezeichen'))] },
      { label: 'Fenster', role: MAC ? 'windowMenu' : undefined, submenu: [
        { role: 'minimize', label: 'Im Dock ablegen' }, { role: 'zoom', label: 'Zoomen' }, { type: 'separator' },
        item('Arbeitsbereich wechseln', 'CmdOrCtrl+Shift+K', () => { const x = w(); if (x) x.switchSpace(x.otherSpaces()[0].id); }), item('Zwei Seiten nebeneinander', 'CmdOrCtrl+Shift+S', () => w()?.toggleSplit()), { type: 'separator' },
        item('Nächster Tab', 'Ctrl+Tab', () => w()?.neighbour(1)), item('Vorheriger Tab', 'Ctrl+Shift+Tab', () => w()?.neighbour(-1)),
        ...(MAC ? [hidden('Cmd+Shift+]', () => w()?.neighbour(1)), hidden('Cmd+Shift+[', () => w()?.neighbour(-1)), hidden('Cmd+Alt+Right', () => w()?.neighbour(1)), hidden('Cmd+Alt+Left', () => w()?.neighbour(-1))] : [hidden('Ctrl+PageDown', () => w()?.neighbour(1)), hidden('Ctrl+PageUp', () => w()?.neighbour(-1))]),
        ...Array.from({ length: 9 }, (_x, i) => hidden(`CmdOrCtrl+${i + 1}`, () => { const x = w(); if (x) x.select(i === 8 ? x.tabs[x.tabs.length - 1] : x.tabs[i]); })),
        ...(MAC ? [{ type: 'separator' }, { role: 'front', label: 'Alle nach vorne bringen' }] : []),
      ].map((x) => x) },
    ]));
  }
}
const TOP_MENU_Y = 84;

const browser = new Browser();
if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on('second-instance', (_e, argv) => { if (browser.running) browser.openLinks(browser.argUrls(argv.slice(1))); });
  app.on('open-url', (e, url) => { e.preventDefault(); if (!isWeb(url) && !mailLink.isMailLink(url)) return; if (browser.running) browser.openLinks([url]); else (browser.earlyUrls ??= []).push(url); });
  app.on('open-file', (e, file) => { e.preventDefault(); const url = require('node:url').pathToFileURL(file).href; if (browser.running) browser.openUrls([url]); else (browser.earlyUrls ??= []).push(url); });
  app.on('activate', () => { if (browser.running && !browser.windows.length) browser.openWindow(); });
  app.on('window-all-closed', () => { if (!MAC) app.quit(); });
  app.on('before-quit', (e) => {
    if (browser.quitOk || !browser.running) return;
    if (browser.downloads.running()) { e.preventDefault(); browser.downloads.confirmQuit().then((ok) => { if (ok) { browser.quitOk = true; app.quit(); } }); return; }
    browser.saveSession(); browser.quitting = true;
  });
  // Electron zeigt bei einem unerwarteten Fehler sonst ein Fenster und wartet, auch mitten im Beenden.
  process.on('uncaughtException', (e) => { console.error('Unerwarteter Fehler:', e?.stack || e); });
  app.on('will-quit', () => { browser.quitting = true; setTimeout(() => app.exit(0), 3000); if (browser.running) { browser.sync.stop(); for (const s of browser.sessions.values()) s.cookies.flushStore().catch(() => {}); browser.store.close(); } });
  app.on('certificate-error', (e, wc, url, error, cert, cb, isMain) => { e.preventDefault(); if (!isMain) return cb(browser.certExceptions.get(hostOf(url)) === cert.fingerprint); browser.certificateError(wc, url, error, cert).then(cb, () => cb(false)); });
  app.on('login', (e, wc, _details, auth, cb) => {
    const tab = browser.tabsByWc.get(wc?.id); if (!tab) return;
    e.preventDefault();
    if (tab !== tab.win.active) return cb();
    tab.win.ask('login', { host: auth.host, realm: auth.realm, proxy: auth.isProxy }, { sticky: true, tab }).then((r) => (r ? cb(String(r.username), String(r.password)) : cb()));
  });
  app.whenReady().then(() => browser.start());
}
if (process.env.BROWSE42_TEST) globalThis.browse42 = browser;
