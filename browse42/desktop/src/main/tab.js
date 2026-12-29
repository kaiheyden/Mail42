'use strict';
const path = require('node:path');
const { WebContentsView, Menu, clipboard, dialog } = require('electron');
const kekse = require('./kekse');
const lesen = require('./lesen');
const { prettyUrl, isWeb, isInternal, hostOf, searchUrl, ENGINES } = require('./urls');

let nextId = 1;
const INTERNAL_TITLES = { start: 'Neuer Tab', verlauf: 'Verlauf', lesezeichen: 'Lesezeichen', downloads: 'Downloads', passwoerter: 'Passwörter', geraete: 'Geräte', einstellungen: 'Einstellungen' };

class Tab {
  /** `source` ist gesetzt, wenn eine Seite das Fenster selbst geöffnet hat (window.open): dann übernimmt der Tab deren webContents. */
  constructor(win, { url = 'browse42://start/', title = '', icon = '', pinned = false, nav = null, opener = null, source = null, sleep = false, space = win.space } = {}) {
    this.id = nextId++;
    this.win = win; this.url = url; this.title = title || INTERNAL_TITLES[hostOf(url)] || ''; this.icon = icon; this.pinned = pinned;
    this.nav = nav; this.opener = opener; this.space = space; this.mate = null; this.right = false;
    this.loading = false; this.audible = false; this.blocked = 0; this.crashed = false; this.failed = null; this.typed = false; this.lastActive = Date.now();
    this.view = null;
    if (source) this.create(source);
    else if (!sleep) this.wake();
  }
  get app() { return this.win.app; }
  get store() { return this.app.store; }
  get session() { return this.app.sessionFor(this.win.isPrivate, this.space); }
  get wc() { return this.view && !this.view.webContents?.isDestroyed() ? this.view.webContents : null; }

  wake() {
    if (this.view) return;
    this.create(null);
    // Solange die alte Seite noch zurückkommt, verschluckt Chromium „Zurück“. So lange ist der Knopf aus.
    this.restoring = !!this.nav?.entries?.length;
    if (this.restoring) this.wc.navigationHistory.restore(this.nav).catch(() => this.load(this.url));
    else this.load(this.url);
  }
  create(source) {
    const webPreferences = {
      session: this.session, preload: path.join(__dirname, '../preload/page.js'),
      sandbox: true, contextIsolation: true, nodeIntegration: false, plugins: true, scrollBounce: true,
      spellcheck: this.store.get('spellcheck'), safeDialogs: true, focusOnNavigation: false,
    };
    this.view = new WebContentsView(source?.webContents ? { webContents: source.webContents } : { webPreferences });
    this.view.setBorderRadius(14);
    this.view.setBackgroundColor(this.app.pageColor());
    this.wcId = this.wc.id;
    this.app.tabsByWc.set(this.wcId, this);
    this.wire();
  }
  load(url, { typed = false, guessed = false } = {}) {
    if (!this.view) this.wake();
    this.restoring = false; this.url = url; this.typed = typed; this.guessed = guessed ? url : null; this.failed = null; this.crashed = false;
    this.win.push();
    this.wc.loadURL(url).catch(() => { /* did-fail-load zeigt die Fehlerseite */ });
  }
  reload(hard) {
    if (!this.wc) return this.wake();
    if (this.crashed) { this.crashed = false; this.view.setVisible(true); }
    if (hard) this.wc.reloadIgnoringCache(); else this.wc.reload();
  }
  countBlocked() { this.blocked++; this.win.pushSoon(); }

  wire() {
    const wc = this.wc, win = () => this.win;
    wc.on('page-title-updated', (_e, title) => {
      if (this.failed) return; // Fehlerseite: der Tab behält den Namen der Seite
      this.title = title;
      if (isWeb(this.url) && !this.win.isPrivate) this.store.setTitle(this.url, title);
      win().push();
    });
    kekse.watch(wc, (url) => this.app.cookiesOff(url), (hidden) => { this.banner = hidden ? 'ausgeblendet' : 'abgelehnt'; });
    wc.on('page-favicon-updated', (_e, icons) => this.fetchIcon(icons));
    wc.on('did-start-loading', () => { this.loading = true; win().push(); });
    wc.on('did-stop-loading', () => { this.loading = false; win().push(); win().saveSoon(); lesen.check(this); });
    wc.on('dom-ready', () => lesen.check(this));
    wc.on('did-start-navigation', (d) => {
      if (!d.isMainFrame || d.isSameDocument) return;
      this.pendingUrl = d.url; this.readable = this.reading = false; this.blocked = 0; this.banner = '';
      win().closePopover(['prompt-perm', 'pw', 'code']);
    });
    wc.on('did-navigate', (_e, url, status) => {
      const previous = this.url;
      this.restoring = false; this.nav = null;
      this.url = url; this.failed = null; this.crashed = false; this.pendingUrl = null;
      if (hostOf(previous) !== hostOf(url)) this.icon = this.win.isPrivate ? '' : this.store.icon(url);
      if (isInternal(url)) this.title = INTERNAL_TITLES[hostOf(url)] || 'Browse42';
      this.record(url, status);
      this.view.setBackgroundColor(isInternal(url) ? this.app.pageColor() : '#ffffff');
      this.app.passwordFlow.navigated(this);
      win().push(); win().saveSoon();
    });
    wc.on('did-navigate-in-page', (_e, url, main) => {
      if (!main) return;
      if (this.reading && url.split('#')[0] !== this.url.split('#')[0]) lesen.toggle(this);
      this.url = url; lesen.check(this, 800); this.record(url, 200); win().push(); win().saveSoon();
    });
    wc.on('did-fail-load', (_e, code, text, url, main) => {
      if (!main || code === -3 || code === -27) return;
      this.restoring = false;
      // https war nur angenommen: einmal mit http versuchen, bevor eine Fehlerseite kommt.
      if (this.guessed === url && [-100, -101, -102, -107, -113, -118, -324].includes(code)) {
        return this.load(url.replace(/^https:/, 'http:'), { typed: this.typed });
      }
      this.url = url; this.failed = { code, text }; this.loading = false; this.title = hostOf(url) || 'Seite nicht erreichbar'; this.icon = '';
      this.app.showErrorPage(this, code, text, url);
      win().push();
    });
    wc.on('render-process-gone', (_e, d) => {
      if (d.reason === 'clean-exit') return;
      this.crashed = true; this.loading = false; this.view.setVisible(false);
      win().push();
    });
    wc.on('audio-state-changed', (e) => { this.audible = e.audible; win().push(); });
    wc.on('focus', () => { win().paneFocused(this); win().contentFocused(); });
    wc.on('enter-html-full-screen', () => win().setPageFullscreen(this, true));
    wc.on('leave-html-full-screen', () => win().setPageFullscreen(this, false));
    wc.on('found-in-page', (_e, r) => win().overlays.find.send('found', { n: r.activeMatchOrdinal, of: r.matches }));
    wc.on('update-target-url', (_e, url) => win().showStatus(url ? prettyUrl(url) : ''));
    wc.on('context-menu', (_e, p) => this.contextMenu(p));
    wc.on('zoom-changed', (_e, dir) => this.zoom(dir === 'in' ? 1 : -1));
    wc.on('will-prevent-unload', (e) => {
      const r = dialog.showMessageBoxSync(this.win.win, { type: 'question', buttons: ['Verlassen', 'Bleiben'], defaultId: 0, cancelId: 1, message: 'Seite verlassen?', detail: 'Deine Eingaben auf dieser Seite gehen vielleicht verloren.' });
      if (r === 0) e.preventDefault(); else this.closing = false;
    });
    wc.on('destroyed', () => { if (!this.gone) win().removeTab(this, { silent: true }); });
    // Webseiten dürfen die eigenen Seiten des Browsers nicht öffnen, und Programme nur nach Rückfrage.
    const guard = (e) => {
      const url = e.url;
      if (isInternal(url) && !isInternal(wc.getURL())) return e.preventDefault();
      if (!/^(https?|browse42|about|data|blob|file|view-source|chrome-error|devtools):/i.test(url)) {
        e.preventDefault();
        if (e.isMainFrame !== false) this.app.openExternal(this, url);
      }
      if (/^file:/i.test(url) && !/^file:/i.test(wc.getURL())) e.preventDefault();
    };
    wc.on('will-frame-navigate', guard);
    wc.on('will-redirect', guard);
    wc.setWindowOpenHandler((d) => {
      if (this.space !== this.win.space) return { action: 'deny' }; // Tab im anderen Arbeitsbereich, gerade nicht zu sehen
      if (isInternal(d.url) && !isInternal(wc.getURL())) return { action: 'deny' };
      if (!/^(https?|about|blob|data|browse42):/i.test(d.url) && d.url) { this.app.openExternal(this, d.url); return { action: 'deny' }; }
      return {
        action: 'allow', outlivesOpener: true,
        overrideBrowserWindowOptions: { webPreferences: { session: this.session, preload: path.join(__dirname, '../preload/page.js'), sandbox: true, contextIsolation: true, nodeIntegration: false, plugins: true, focusOnNavigation: false } },
        createWindow: (options) => {
          const tab = this.win.addTab({ url: d.url || 'about:blank', source: options, opener: this }, { background: d.disposition === 'background-tab', after: this });
          return tab.wc;
        },
      };
    });
  }
  record(url, status) {
    if (this.win.isPrivate || !isWeb(url) || status >= 400 || url === this.lastRecorded) return;
    this.lastRecorded = url;
    this.store.addVisit(url, "", this.typed);
    this.typed = false;
  }
  async fetchIcon(urls) {
    const page = this.url;
    const pick = urls.find((u) => /\.svg(\?|$)/i.test(u)) || urls[0];
    if (!pick || !isWeb(page)) return;
    try {
      let data = pick;
      if (!pick.startsWith('data:image/')) {
        const res = await this.session.fetch(pick, { signal: AbortSignal.timeout(8000) });
        const type = (res.headers.get('content-type') || '').split(';')[0];
        const buf = Buffer.from(await res.arrayBuffer());
        if (!res.ok || !buf.length || buf.length > 150000 || !/^image\/|octet-stream/.test(type)) return;
        data = `data:${type.startsWith('image/') ? type : 'image/x-icon'};base64,${buf.toString('base64')}`;
      }
      if (hostOf(this.url) !== hostOf(page) || data.length > 200000) return;
      this.icon = data;
      if (!this.win.isPrivate) this.store.setIcon(page, data);
      this.win.push();
    } catch { /* Seite ohne erreichbares Symbol */ }
  }
  zoom(step) {
    const wc = this.wc; if (!wc) return;
    const levels = [0.25, 0.33, 0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3, 4, 5];
    const now = wc.getZoomFactor();
    const next = step === 0 ? 1 : step > 0 ? levels.find((l) => l > now + 0.01) : levels.filter((l) => l < now - 0.01).pop();
    if (next) wc.setZoomFactor(next);
    this.win.push();
  }
  state() {
    const nav = this.wc?.navigationHistory;
    return {
      id: this.id, url: this.url, pretty: prettyUrl(this.url), title: this.title || prettyUrl(this.url) || 'Neuer Tab', icon: this.icon, pinned: this.pinned,
      loading: this.loading, audible: this.audible, muted: this.wc?.isAudioMuted() ?? false, internal: isInternal(this.url), start: this.url.startsWith('browse42://start'),
      back: !this.restoring && (nav?.canGoBack() ?? false), forward: !this.restoring && (nav?.canGoForward() ?? false), blocked: this.blocked, readable: !!this.readable, reading: !!this.reading, crashed: this.crashed,
      mate: this.mate?.id ?? null, zoom: Math.round((this.wc?.getZoomFactor() ?? 1) * 100), secure: /^https:/.test(this.url) && !this.failed && !this.app.certExceptions.has(hostOf(this.url)), web: isWeb(this.url), failed: !!this.failed,
    };
  }
  /** Arbeitsbereich und, bei zwei Seiten nebeneinander, das gemeinsame Kennzeichen des Paars. */
  place() { return { space: this.space, ...(this.mate ? { pair: Math.min(this.id, this.mate.id), right: this.right } : {}) }; }
  snapshot() {
    const url = this.url;
    if (this.wc && !this.failed && !this.restoring) {
      const h = this.wc.navigationHistory;
      const all = h.getAllEntries(), i = h.getActiveIndex(), from = Math.max(0, i - 10);
      return { url, title: this.title, pinned: this.pinned, ...this.place(), nav: { index: i - from, entries: all.slice(from, i + 11).map(({ url: u, title, pageState }) => ({ url: u, title, ...(pageState && pageState.length < 20000 ? { pageState } : {}) })) } };
    }
    return { url, title: this.title, pinned: this.pinned, ...this.place(), nav: this.nav };
  }
  contextMenu(p) {
    const wc = this.wc, win = this.win, items = [];
    const add = (label, click, more = {}) => items.push({ label, click, ...more });
    const sep = () => items.length && items[items.length - 1].type !== 'separator' && items.push({ type: 'separator' });
    if (p.linkURL) {
      const web = isWeb(p.linkURL);
      if (web) {
        add('Link in neuem Tab öffnen', () => win.addTab({ url: p.linkURL }, { background: true, after: this }));
        add('Link daneben öffnen', () => win.beside(this, p.linkURL));
        add('Link in neuem Fenster öffnen', () => this.app.openWindow({ isPrivate: win.isPrivate, urls: [p.linkURL], space: win.space }));
        if (!win.isPrivate) for (const s of win.otherSpaces()) add(`Link in ${s.name} öffnen`, () => win.switchSpace(s.id, p.linkURL));
        if (!win.isPrivate) add('Link in Inkognito-Fenster öffnen', () => this.app.openWindow({ isPrivate: true, urls: [p.linkURL] }));
        add('Link sichern', () => wc.downloadURL(p.linkURL));
      }
      add('Adresse des Links kopieren', () => clipboard.writeText(p.linkURL.replace(/^mailto:/, '')));
      sep();
    }
    if (p.mediaType === 'image' && p.srcURL) {
      add('Bild in neuem Tab öffnen', () => win.addTab({ url: p.srcURL }, { after: this }), { enabled: isWeb(p.srcURL) });
      add('Bild sichern', () => wc.downloadURL(p.srcURL));
      add('Bild kopieren', () => wc.copyImageAt(p.x, p.y));
      add('Bildadresse kopieren', () => clipboard.writeText(p.srcURL));
      sep();
    }
    if (p.misspelledWord) {
      for (const w of p.dictionarySuggestions.slice(0, 5)) add(w, () => wc.replaceMisspelling(w));
      add('Zum Wörterbuch hinzufügen', () => this.session.addWordToSpellCheckerDictionary(p.misspelledWord));
      sep();
    }
    const text = p.selectionText.trim();
    if (p.isEditable) {
      items.push({ role: 'undo', label: 'Rückgängig', enabled: p.editFlags.canUndo }, { role: 'redo', label: 'Wiederholen', enabled: p.editFlags.canRedo }, { type: 'separator' },
        { role: 'cut', label: 'Ausschneiden', enabled: p.editFlags.canCut }, { role: 'copy', label: 'Kopieren', enabled: p.editFlags.canCopy }, { role: 'paste', label: 'Einfügen', enabled: p.editFlags.canPaste },
        { role: 'pasteAndMatchStyle', label: 'Ohne Formatierung einfügen', enabled: p.editFlags.canPaste }, { role: 'selectAll', label: 'Alles auswählen' });
      sep();
    } else if (text) {
      items.push({ role: 'copy', label: 'Kopieren' });
      const short = text.length > 28 ? text.slice(0, 27) + '…' : text;
      add(`„${short.replace(/&/g, '&&')}“ mit ${ENGINES[this.store.get('engine')].name} suchen`, () => win.addTab({ url: searchUrl(text.slice(0, 1500), this.store.get('engine')) }, { after: this }));
      if (isWeb(this.url)) add('Deep Thought dazu fragen', () => win.panel.about(text));
      sep();
    }
    if (!p.linkURL && !text && !p.isEditable && p.mediaType === 'none') {
      add('Zurück', () => wc.navigationHistory.goBack(), { enabled: wc.navigationHistory.canGoBack() });
      add('Vor', () => wc.navigationHistory.goForward(), { enabled: wc.navigationHistory.canGoForward() });
      add('Neu laden', () => this.reload());
      sep();
      if (!isInternal(this.url)) {
        if (this.readable) add(this.reading ? 'Lesemodus schließen' : 'Lesemodus', () => lesen.toggle(this));
        items.push(this.app.mailEntry(win, this));
        add('Als PDF sichern …', () => this.app.savePdf(this));
        add('Drucken …', () => wc.print());
        sep();
        add('Quelltext anzeigen', () => win.addTab({ url: 'view-source:' + this.url }, { after: this }), { enabled: isWeb(this.url) });
      }
    }
    if (!isInternal(this.url)) add('Untersuchen', () => { wc.inspectElement(p.x, p.y); });
    while (items.length && items[items.length - 1].type === 'separator') items.pop();
    if (items.length) Menu.buildFromTemplate(items).popup({ window: win.win });
  }
  destroy() {
    if (this.gone) return;
    this.gone = true;
    const wc = this.wc;
    this.app.tabsByWc.delete(this.wcId);
    if (wc) { wc.close({ waitForBeforeUnload: false }); }
    this.view = null;
  }
}

module.exports = { Tab, INTERNAL_TITLES };
