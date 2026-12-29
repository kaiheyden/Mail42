'use strict';
const path = require('node:path');
const { BrowserWindow, WebContentsView, Menu, screen, clipboard } = require('electron');
const { Tab } = require('./tab');
const lesen = require('./lesen');
const { Panel } = require('./panel');
const { resolveInput, prettyUrl, isWeb, isInternal, searchUrl, ENGINES, hostOf } = require('./urls');

const MAC = process.platform === 'darwin';
const UI_PRELOAD = path.join(__dirname, '../preload/ui.js');
/** Arbeitsbereiche: getrennte Tabs, Cookies und Anmeldungen. */
const SPACES = [{ id: 'privat', name: 'Privat' }, { id: 'klug', name: 'Klug' }];
const GAP = 8;
const TABS_H = 42, BAR_H = 44, BOOK_H = 32;

/** Kleine Fläche über der Webseite: Vorschläge, Suche in der Seite, Rückfragen, Status. */
class Overlay {
  constructor(win, slot) {
    this.win = win; this.slot = slot; this.visible = false; this.size = { width: 10, height: 10 }; this.queue = [];
    this.view = new WebContentsView({ webPreferences: { preload: UI_PRELOAD, sandbox: true, contextIsolation: true, transparent: true } });
    this.view.setBackgroundColor('#00000000');
    this.view.setVisible(false);
    win.win.contentView.addChildView(this.view);
    win.app.uiByWc.set(this.view.webContents.id, win);
    const wc = this.view.webContents;
    wc.on('will-navigate', (e) => e.preventDefault());
    wc.setWindowOpenHandler(() => ({ action: 'deny' }));
    if (slot === 'popover') wc.on('blur', () => { if (this.visible && !this.sticky) win.closePopover(); });
    wc.once('did-finish-load', () => { this.ready = true; this.queue.splice(0).forEach((m) => wc.send(...m)); });
    wc.loadURL(`browse42://ui/overlay.html?slot=${slot}&dark=${win.app.isDark() ? 1 : 0}`);
  }
  send(...m) { if (this.view.webContents.isDestroyed()) return; if (this.ready) this.view.webContents.send(...m); else this.queue.push(m); }
  place(bounds) { this.view.setBounds(Object.fromEntries(Object.entries(bounds).map(([k, v]) => [k, Math.max(0, Math.round(v))]))); }
  show(focus) {
    this.win.win.contentView.addChildView(this.view); // nach oben holen
    this.view.setVisible(true); this.visible = true;
    if (focus) this.view.webContents.focus();
  }
  hide() { if (!this.visible) return; this.visible = false; this.view.setVisible(false); }
}

class Win {
  constructor(app, { isPrivate = false, bounds = null, space = 'privat' } = {}) {
    this.app = app; this.isPrivate = isPrivate; this.tabs = []; this.active = null; this.closedTabs = []; this.fullscreenTab = null; this.popover = null;
    this.space = SPACES.some((s) => s.id === space) ? space : 'privat'; this.parked = {}; this.ratio = 0.5;
    app.sessionFor(isPrivate); // meldet browse42:// an, bevor die Oberfläche lädt
    const area = screen.getPrimaryDisplay().workArea;
    const size = { width: Math.min(1360, area.width - 60), height: Math.min(900, area.height - 40) };
    this.win = new BrowserWindow({
      ...size, ...this.visibleBounds(bounds), minWidth: 560, minHeight: 400, show: false, backgroundColor: '#000000', title: 'Browse42',
      titleBarStyle: 'hidden', ...(MAC ? { trafficLightPosition: { x: 15, y: 14 } } : { titleBarOverlay: { color: '#00000000', symbolColor: '#d1d1d6', height: TABS_H } }),
      icon: MAC ? undefined : path.join(__dirname, '../ui/icon.png'),
      webPreferences: { preload: UI_PRELOAD, sandbox: true, contextIsolation: true, spellcheck: false },
    });
    if (!MAC) this.win.setMenuBarVisibility(false);
    app.uiByWc.set(this.win.webContents.id, this);
    this.win.webContents.on('will-navigate', (e) => e.preventDefault());
    this.win.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    this.win.webContents.once('did-finish-load', () => { this.ready = true; this.push(); });
    this.win.webContents.loadURL('browse42://ui/shell.html');
    this.win.once('ready-to-show', () => { if (bounds?.maximized) this.win.maximize(); this.win.show(); });
    this.panel = new Panel(this);
    this.overlays = {};
    for (const slot of ['status', 'find', 'suggest', 'popover']) this.overlays[slot] = new Overlay(this, slot);
    for (const e of ['resize', 'maximize', 'unmaximize', 'enter-full-screen', 'leave-full-screen']) this.win.on(e, () => { this.layout(); this.push(); });
    this.win.on('resize', () => { this.closePopover(); this.overlays.suggest.hide(); });
    this.win.on('focus', () => { app.lastWindow = this; app.buildMenu(); });
    this.win.on('app-command', (_e, c) => { if (c === 'browser-backward') this.back(); if (c === 'browser-forward') this.forward(); });
    this.win.on('swipe', (_e, dir) => { if (dir === 'left') this.back(); if (dir === 'right') this.forward(); });
    this.win.on('close', () => { this.closing = true; app.saveSession(); });
    this.win.on('closed', () => {
      this.dead = true;
      for (const t of this.allTabs()) t.destroy(); this.tabs = []; this.parked = {};
      for (const o of Object.values(this.overlays)) if (!o.view.webContents?.isDestroyed()) o.view.webContents?.close();
      this.panel.destroy();
      this.answer?.(null);
      app.windowClosed(this);
    });
  }
  visibleBounds(b) {
    if (!b) return {};
    const { x, y, width, height } = b;
    const ok = screen.getAllDisplays().some(({ workArea: a }) => x < a.x + a.width - 80 && x + width > a.x + 80 && y >= a.y - 10 && y < a.y + a.height - 80);
    return ok ? { x, y, width, height } : { width, height };
  }

  // ---------- Anordnung ----------
  headerHeight() { return TABS_H + BAR_H + (this.barVisible() ? BOOK_H : 0); }
  barVisible() { return this.store.get('bookmarksBar') && this.app.hasBookmarks(); }
  get store() { return this.app.store; }
  contentRect() {
    const [w, h] = this.win.getContentSize();
    const top = this.fullscreenTab ? 0 : this.headerHeight();
    return { x: 0, y: top, width: Math.max(200, w - (this.fullscreenTab ? 0 : this.panel.width())), height: Math.max(0, h - top) };
  }
  layout() {
    if (this.dead) return;
    const r = this.contentRect();
    for (const [t, b] of this.panes()) if (t.view) { t.view.setBounds(b); t.view.setBorderRadius(this.fullscreenTab ? 0 : 14); }
    if (this.panel.view) { const [w] = this.win.getContentSize(), side = this.panel.width(); this.panel.view.setVisible(this.panel.open && !this.fullscreenTab); if (side) this.panel.view.setBounds({ x: w - side, y: r.y, width: side, height: r.height }); }
    const p = this.activeRect();
    if (this.overlays.find.visible) this.overlays.find.place({ x: p.x + p.width - 392, y: p.y + 6, width: 380, height: 66 });
  }
  /** Sichtbare Seiten mit ihrem Platz: eine, oder zwei nebeneinander. */
  panes() {
    const r = this.contentRect(), a = this.active; if (!a) return [];
    if (!a.mate || this.fullscreenTab) return [[a, r]];
    const [left, right] = a.right ? [a.mate, a] : [a, a.mate], w = Math.round((r.width - GAP) * this.ratio);
    return [[left, { ...r, width: w }], [right, { ...r, x: r.x + w + GAP, width: r.width - w - GAP }]];
  }
  activeRect() { return this.panes().find(([t]) => t === this.active)?.[1] ?? this.contentRect(); }

  // ---------- Zwei Seiten nebeneinander ----------
  join(tab, mate) {
    if (!tab || !mate || tab === mate) return;
    for (const t of [tab, mate]) this.split(t, false);
    if (tab.pinned !== mate.pinned) mate.pinned = tab.pinned;
    tab.mate = mate; mate.mate = tab; tab.right = false; mate.right = true;
    this.tabs.splice(this.tabs.indexOf(mate), 1); this.tabs.splice(this.tabs.indexOf(tab) + 1, 0, mate);
    this.ratio = 0.5; this.select(mate);
  }
  /** Trennt ein Paar. Der andere Tab bleibt offen. */
  split(tab, show = true) {
    const m = tab?.mate; if (!m) return;
    tab.mate = m.mate = null; if (m !== this.active) m.view?.setVisible(false); if (tab !== this.active) tab.view?.setVisible(false);
    if (show) { this.layout(); this.push(); this.saveSoon(); }
  }
  beside(tab, url) {
    const t = this.addTab(url ? { url } : {}, { after: tab, background: true });
    this.join(tab, t); if (!url) this.focusAddress();
  }
  toggleSplit() { const a = this.active; if (a?.mate) this.split(a); else if (a) this.beside(a); }
  paneFocused(tab) {
    if (this.active === tab || this.active?.mate !== tab) return;
    this.active = tab; tab.lastActive = Date.now(); this.closeFind(false); this.push(); this.saveSoon();
  }
  setRatio(r) { this.ratio = Math.max(0.2, Math.min(0.8, Number(r) || 0.5)); this.layout(); this.push(); }

  // ---------- Arbeitsbereiche ----------
  get session() { return this.app.sessionFor(this.isPrivate, this.space); }
  allTabs() { return [...this.tabs, ...Object.values(this.parked).flatMap((p) => p.tabs)]; }
  otherSpaces() { return SPACES.filter((s) => s.id !== this.space); }
  switchSpace(id, url) {
    if (this.isPrivate || this.dead || !SPACES.some((s) => s.id === id)) return;
    if (id !== this.space) {
      this.closePopover(); this.overlays.suggest.hide(); this.overlays.status.hide(); this.closeFind(false); this.fullscreenTab = null;
      this.active?.view?.setVisible(false); this.active?.mate?.view?.setVisible(false);
      this.parked[this.space] = { tabs: this.tabs, active: this.active, closedTabs: this.closedTabs };
      const p = this.parked[id]; delete this.parked[id];
      this.space = id; this.tabs = p?.tabs ?? []; this.closedTabs = p?.closedTabs ?? []; this.active = null;
      if (!url) { if (this.tabs.length) this.select(p.active || this.tabs[0]); else this.newTab(); }
    }
    if (url) this.addTab({ url });
    this.push(); this.saveSoon();
  }
  spaceMenu() {
    const n = (id) => (id === this.space ? this.tabs : this.parked[id]?.tabs || []).length;
    Menu.buildFromTemplate([
      ...SPACES.map((s) => ({ label: `${s.name}${n(s.id) ? ` (${n(s.id)} ${n(s.id) === 1 ? 'Tab' : 'Tabs'})` : ''}`, type: 'checkbox', checked: s.id === this.space, click: () => this.switchSpace(s.id) })),
      { type: 'separator' }, { label: 'Eigene Tabs und Anmeldungen je Bereich', enabled: false },
    ]).popup({ window: this.win });
  }
  setPageFullscreen(tab, on) {
    if (tab !== this.active) return;
    this.fullscreenTab = on ? tab : null; tab.mate?.view?.setVisible(!on);
    this.closePopover(); this.overlays.suggest.hide(); this.overlays.status.hide();
    this.layout(); this.push();
  }

  // ---------- Zustand an die Oberfläche ----------
  push() { if (!this.pushing) { this.pushing = true; setImmediate(() => { this.pushing = false; this.sendState(); }); } }
  pushSoon() { this.soon ??= setTimeout(() => { this.soon = null; this.push(); }, 300); }
  sendState() {
    if (this.dead || !this.ready) return;
    this.panel.push();
    const a = this.active?.state() ?? null;
    if (a?.web) a.bookmarked = !!this.store.bookmarkFor(a.url);
    if (a?.web) a.shield = this.app.shieldOn(a.url);
    this.win.setTitle(a && !this.isPrivate ? `${a.title} – Browse42` : 'Browse42');
    this.win.webContents.send('state', {
      space: this.isPrivate ? null : SPACES.find((s) => s.id === this.space), split: this.active?.mate && !this.fullscreenTab ? this.panes().map(([t, r]) => ({ id: t.id, ...r })) : null,
      tabs: this.tabs.map((t) => t.state()), activeId: this.active?.id ?? null, active: a, isPrivate: this.isPrivate, mac: MAC,
      fullscreen: this.win.isFullScreen(), thinking: this.panel.open, bar: this.barVisible(), bookmarks: this.barVisible() ? this.app.barItems() : [],
      downloads: this.app.downloads.summary(this), engine: ENGINES[this.store.get('engine')].name, update: this.app.updateInfo ?? null,
    });
  }

  // ---------- Tabs ----------
  addTab(options = {}, { background = false, after = null, index = null } = {}) {
    const tab = new Tab(this, options);
    let at = this.tabs.length;
    if (index != null) at = index;
    else if (after && this.tabs.includes(after)) {
      at = this.tabs.indexOf(after) + 1;
      while (this.tabs[at]?.opener === after) at++;
    }
    const pinned = this.tabs.filter((t) => t.pinned).length;
    at = tab.pinned ? Math.min(at, pinned) : Math.max(at, pinned);
    this.tabs.splice(at, 0, tab);
    if (!background || !this.active) this.select(tab);
    else { tab.view?.setVisible(false); if (tab.view) { tab.view.setBounds(this.contentRect()); this.win.contentView.addChildView(tab.view, 0); } }
    this.push(); this.saveSoon();
    return tab;
  }
  /** Tab aus der letzten Sitzung: lädt erst, wenn er angeklickt wird. */
  addTabSleeping(t, into = this.tabs) {
    const tab = new Tab(this, { url: t.url, title: t.title, pinned: t.pinned, nav: t.nav, icon: this.isPrivate ? '' : this.store.icon(t.url), sleep: true, space: SPACES.some((s) => s.id === t.space) ? t.space : 'privat' });
    const mate = t.pair && into.find((x) => x.pairId === t.pair && !x.mate); tab.pairId = t.pair; tab.right = !!t.right;
    if (mate && mate.right !== tab.right) { tab.mate = mate; mate.mate = tab; }
    into.push(tab);
    return tab;
  }
  newTab() { const t = this.addTab({}); this.focusAddress(); return t; }
  select(tab) {
    if (!tab || this.dead) return;
    const old = this.active;
    this.active = tab; tab.lastActive = Date.now();
    tab.wake(); tab.mate?.wake();
    this.closePopover(); this.overlays.suggest.hide(); this.overlays.status.hide(); this.closeFind(false);
    if (this.fullscreenTab && this.fullscreenTab !== tab) this.fullscreenTab = null;
    const seen = [tab, ...(tab.mate ? [tab.mate] : [])];
    for (const t of seen) this.win.contentView.addChildView(t.view, 0);
    this.layout();
    for (const t of seen) t.view.setVisible(!t.crashed);
    for (const t of [old, old?.mate]) if (t && !seen.includes(t)) t.view?.setVisible(false);
    if (tab.url.startsWith('browse42://start')) this.focusAddress(); else tab.wc.focus();
    this.push(); this.saveSoon();
  }
  tab(id) { return this.tabs.find((t) => t.id === id); }
  closeTab(tab) {
    if (!tab || tab.gone) return;
    // Seiten mit ungesicherten Eingaben fragen nach, dafür schließt Chromium den Tab selbst.
    if (tab.wc && isWeb(tab.url) && !tab.crashed) {
      tab.closing = true;
      tab.snap = tab.snapshot();
      tab.wc.close({ waitForBeforeUnload: true });
      return;
    }
    this.removeTab(tab);
  }
  removeTab(tab) {
    const i = this.tabs.indexOf(tab), mate = tab.mate; this.split(tab, false);
    if (i < 0) return this.removeParked(tab);
    if (!tab.moved && (isWeb(tab.url) || isInternal(tab.url)) && !tab.url.startsWith('browse42://start')) {
      this.closedTabs.push({ ...(tab.snap || tab.snapshot()), index: i });
      if (this.closedTabs.length > 25) this.closedTabs.shift();
    }
    this.tabs.splice(i, 1);
    if (tab.view && !this.dead) this.win.contentView.removeChildView(tab.view);
    if (!tab.moved) tab.destroy();
    if (this.dead || this.closing) return;
    if (!this.tabs.length) { const other = Object.keys(this.parked).find((k) => this.parked[k].tabs.length); this.active = null; if (other) { this.switchSpace(other); delete this.parked[tab.space]; return; } return this.win.close(); }
    if (this.active === tab) {
      this.active = null;
      if (this.fullscreenTab === tab) this.fullscreenTab = null;
      const opener = tab.opener && this.tabs.includes(tab.opener) && this.tabs[i]?.opener !== tab.opener ? tab.opener : null;
      this.select(mate || opener || this.tabs[Math.min(i, this.tabs.length - 1)]);
    }
    this.push(); this.saveSoon();
  }
  /** Eine Seite im gerade nicht sichtbaren Arbeitsbereich hat sich selbst geschlossen. */
  removeParked(tab) {
    for (const [k, p] of Object.entries(this.parked)) {
      const i = p.tabs.indexOf(tab); if (i < 0) continue;
      p.tabs.splice(i, 1); if (p.active === tab) p.active = p.tabs[Math.min(i, p.tabs.length - 1)] || null; if (!p.tabs.length) delete this.parked[k];
      if (tab.view && !this.dead) this.win.contentView.removeChildView(tab.view); tab.destroy(); this.saveSoon();
    }
  }
  reopen() {
    const t = this.closedTabs.pop();
    if (t) this.addTab({ url: t.url, title: t.title, nav: t.nav, pinned: t.pinned, icon: this.isPrivate ? '' : this.store.icon(t.url) }, { index: t.index });
    else if (!this.isPrivate) this.app.reopenWindow();
  }
  moveTab(id, to) {
    const tab = this.tab(id); if (!tab) return;
    this.tabs.splice(this.tabs.indexOf(tab), 1);
    const pinned = this.tabs.filter((t) => t.pinned).length;
    to = tab.pinned ? Math.min(to, pinned) : Math.max(to, pinned);
    this.tabs.splice(to, 0, tab);
    this.push(); this.saveSoon();
  }
  pin(tab) { tab.pinned = !tab.pinned; this.moveTab(tab.id, this.tabs.filter((t) => t.pinned && t !== tab).length); }
  neighbour(step) { const i = this.tabs.indexOf(this.active); this.select(this.tabs[(i + step + this.tabs.length) % this.tabs.length]); }
  detach(tab) {
    if (this.tabs.length < 2) return;
    const next = this.app.openWindow({ isPrivate: this.isPrivate, space: this.space, urls: [], bounds: { ...this.win.getBounds(), x: this.win.getBounds().x + 40, y: this.win.getBounds().y + 40 } });
    tab.moved = true; this.removeTab(tab); tab.moved = false;
    tab.win = next; tab.opener = null; tab.pinned = false;
    next.tabs.push(tab); next.select(tab);
  }
  tabMenu(id) {
    const tab = this.tab(id); if (!tab) return;
    const i = this.tabs.indexOf(tab);
    Menu.buildFromTemplate([
      { label: 'Neuer Tab rechts', click: () => { this.addTab({}, { index: i + 1 }); this.focusAddress(); } },
      { label: 'Neu laden', click: () => tab.reload() },
      this.app.sendEntry(this, tab),
      { label: 'Duplizieren', click: () => { const s = tab.snapshot(); this.addTab({ url: s.url, title: s.title, nav: s.nav, icon: tab.icon }, { index: i + 1 }); } },
      { label: tab.pinned ? 'Nicht mehr anheften' : 'Anheften', click: () => this.pin(tab) },
      { label: tab.wc?.isAudioMuted() ? 'Ton einschalten' : 'Stummschalten', enabled: !!tab.wc, click: () => { tab.wc.setAudioMuted(!tab.wc.isAudioMuted()); this.push(); } },
      ...(tab.mate ? [{ label: 'Nebeneinander beenden', click: () => this.split(tab) }] : tab === this.active ? [{ label: 'Neue Seite daneben', click: () => this.beside(tab) }] : [{ label: 'Neben der aktuellen Seite zeigen', click: () => this.join(this.active, tab) }]),
      ...(this.isPrivate || !isWeb(tab.url) ? [] : this.otherSpaces().map((s) => ({ label: `In ${s.name} öffnen`, click: () => this.switchSpace(s.id, tab.url) }))),
      { label: 'In neues Fenster', enabled: this.tabs.length > 1, click: () => this.detach(tab) },
      { type: 'separator' },
      { label: 'Schließen', click: () => this.closeTab(tab) },
      { label: 'Andere Tabs schließen', enabled: this.tabs.length > 1, click: () => this.tabs.filter((t) => t !== tab && !t.pinned).forEach((t) => this.closeTab(t)) },
      { label: 'Tabs rechts schließen', enabled: i < this.tabs.length - 1, click: () => this.tabs.slice(i + 1).forEach((t) => this.closeTab(t)) },
      { type: 'separator' },
      { label: 'Geschlossenen Tab öffnen', enabled: this.closedTabs.length > 0, click: () => this.reopen() },
    ]).popup({ window: this.win });
  }

  // ---------- Navigation ----------
  back() {
    if (this.active?.reading) return lesen.toggle(this.active);
    const h = this.active?.wc?.navigationHistory; if (h?.canGoBack() && !this.active.restoring) h.goBack();
  }
  forward() { const h = this.active?.wc?.navigationHistory; if (h?.canGoForward() && !this.active.restoring) h.goForward(); }
  historyMenu(dir) {
    const h = this.active?.wc?.navigationHistory; if (!h) return;
    const i = h.getActiveIndex(), all = h.getAllEntries().map((e, n) => ({ ...e, n }));
    const list = dir === 'back' ? all.slice(Math.max(0, i - 12), i).reverse() : all.slice(i + 1, i + 13);
    if (list.length) Menu.buildFromTemplate(list.map((e) => ({ label: (e.title || prettyUrl(e.url) || 'Neuer Tab').slice(0, 70).replace(/&/g, '&&'), click: () => h.goToIndex(e.n) }))).popup({ window: this.win });
  }
  go(text, { newTab = false } = {}) {
    const r = resolveInput(text, this.store.get('engine'));
    if (!r) return;
    this.overlays.suggest.hide();
    const opts = { typed: !r.search, guessed: r.guessed };
    if (newTab) this.addTab({ url: 'about:blank' }, { after: this.active }).load(r.url, opts);
    else { this.active.load(r.url, opts); this.active.wc.focus(); }
  }
  openInternal(page) {
    const url = `browse42://${page}/`;
    const there = this.tabs.find((t) => t.url.startsWith(url));
    if (there) this.select(there);
    else if (this.active?.url.startsWith('browse42://start')) { this.active.load(url); this.active.wc.focus(); } else this.addTab({ url });
  }
  focusAddress() { this.closePopover(); this.win.webContents.focus(); this.win.webContents.send('focus-address'); }
  contentFocused() { this.overlays.suggest.hide(); this.closePopover(); if (!this.win.webContents.isDestroyed()) this.win.webContents.send('content-focused'); }

  // ---------- Vorschläge der Adresszeile ----------
  async suggest(query, box, grow) {
    this.suggestRun = (this.suggestRun || 0) + 1;
    const run = this.suggestRun, q = query.trim(), engine = this.store.get('engine');
    if (!q) { this.overlays.suggest.hide(); return { items: [] }; }
    const resolved = resolveInput(q, engine);
    const items = [resolved.search
      ? { kind: 'search', text: q, sub: `Suche mit ${ENGINES[engine].name}`, url: resolved.url }
      : { kind: 'url', text: prettyUrl(resolved.url), sub: 'Öffnen', input: q }];
    const seen = new Set([prettyUrl(resolved.url)]);
    const add = (it) => { const key = prettyUrl(it.url); if (!seen.has(key) && items.length < 8) { seen.add(key); items.push(it); } };
    const words = q.toLowerCase().split(/\s+/), hit = (t, u) => words.every((w) => (t + ' ' + u).toLowerCase().includes(w));
    if (q.length > 1) this.tabs.filter((t) => t !== this.active && !t.url.startsWith('browse42://start') && hit(t.title, t.url)).slice(0, 2).forEach((t) => add({ kind: 'tab', text: t.title, sub: 'Zu offenem Tab wechseln', url: t.url, tabId: t.id, icon: t.icon }));
    if (q.length > 1) this.app.bookmarkList().filter((b) => hit(b.title, b.url)).slice(0, 3).forEach((b) => add({ kind: 'bookmark', text: b.title, sub: prettyUrl(b.url), url: b.url, icon: b.icon }));
    const pages = this.store.searchPages(q, 5);
    pages.forEach((p) => add({ kind: 'history', text: p.title || prettyUrl(p.url), sub: prettyUrl(p.url), url: p.url, icon: this.store.icon(p.url) }));
    // Ergänzen wie in Chrome: „hei“ wird zu „heise.de“, wenn die Seite schon besucht wurde.
    let complete = '';
    if (grow && !/\s/.test(q)) {
      const hosts = pages.filter((p) => p.typed || p.visits > 1).map((p) => hostOf(p.url).replace(/^www\./, ''));
      complete = hosts.find((h) => h.startsWith(q.toLowerCase()) && h !== q.toLowerCase()) || '';
      if (complete) { items.unshift({ kind: 'url', text: complete, sub: 'Öffnen', input: complete, url: complete, icon: this.store.icon('https://' + complete) || this.store.icon('https://www.' + complete) }); const dup = items.findIndex((it, i) => i > 0 && prettyUrl(it.url) === complete); if (dup > 0) items.splice(dup, 1); }
    }
    this.lastItems = items;
    this.showSuggest(items, box);
    // Vorschläge der Suchmaschine: nie im privaten Fenster, nie für Adressen, abschaltbar.
    if (resolved.search && !this.isPrivate && this.store.get('suggest') && ENGINES[engine].suggest && q.length < 100) {
      this.app.remoteSuggest(engine, q).then((list) => {
        if (run !== this.suggestRun || !this.overlays.suggest.visible) return;
        list.filter((s) => s.toLowerCase() !== q.toLowerCase()).slice(0, 5).forEach((s) => add({ kind: 'search', text: s, url: searchUrl(s, engine) }));
        this.showSuggest(items, box);
        this.win.webContents.send('suggest-items', { query, items });
      });
    }
    return { items, complete };
  }
  showSuggest(items, box) {
    const o = this.overlays.suggest;
    o.send('suggest', { items, dark: this.app.isDark() });
    o.place({ x: box.x - 16, y: box.y + box.height, width: box.width + 32, height: items.length * 42 + 12 + 34 });
    if (!o.visible) o.show(false);
  }
  pick(item, newTab) {
    this.overlays.suggest.hide();
    if (item.kind === 'tab') { const t = this.tab(item.tabId); if (t) { this.select(t); return; } }
    if (item.input) return this.go(item.input, { newTab });
    if (newTab) return this.addTab({ url: item.url }, { after: this.active });
    this.active.load(item.url, { typed: item.kind !== 'search' }); this.active.wc.focus();
  }

  // ---------- Kleine Fenster ----------
  /** Zeigt eine Rückfrage oder Karte. Liefert die Antwort, oder null, wenn sie weggeklickt wurde. */
  ask(kind, data = {}, { anchor = 'left', at = null, sticky = false, focus = true, tab = null } = {}) {
    this.closePopover();
    const o = this.overlays.popover;
    o.sticky = sticky;
    this.popover = { kind, anchor, at, focus, tab };
    this.askId = (this.askId || 0) + 1;
    o.send('popover', { id: this.askId, kind, data, dark: this.app.isDark(), isPrivate: this.isPrivate });
    return new Promise((resolve) => { this.answer = (v) => { this.answer = null; resolve(v); }; });
  }
  popoverSized({ id, width, height }) {
    if (id !== this.askId || !this.popover) return;
    const p = this.popover, r = { ...this.contentRect(), width: this.win.getContentSize()[0] }, o = this.overlays.popover;
    height = Math.min(height, r.height - 4);
    let x = p.anchor === 'right' ? r.width - width : 0, y = r.y - 6;
    if (p.at) { x = p.at.x; y = p.at.y; if (y + height > r.y + r.height && p.at.above) y = Math.max(r.y, p.at.above - height); }
    o.place({ x: Math.max(0, Math.min(x, r.width - width)), y: Math.max(0, y), width, height });
    if (!o.visible) o.show(p.focus);
  }
  updatePopover(kind, data) { if (this.popover?.kind === kind) this.overlays.popover.send('popover', { id: this.askId, kind, data, dark: this.app.isDark(), isPrivate: this.isPrivate }); }
  closePopover(only) {
    if (!this.popover || (only && !only.includes(this.popover.kind))) return;
    this.popover = null; this.askId++;
    this.overlays.popover.hide(); this.overlays.popover.send('clear');
    this.answer?.(null);
  }
  reply(value) {
    if (!this.popover) return;
    const { focus } = this.popover, answer = this.answer;
    this.popover = null; this.answer = null; this.askId++;
    this.overlays.popover.hide(); this.overlays.popover.send('clear');
    if (focus) this.active?.wc?.focus();
    answer?.(value);
  }
  toast(text) {
    if (this.dead) return;
    this.overlays.status.send('toast', { text, dark: this.app.isDark() });
    const r = this.contentRect();
    this.overlays.status.place({ x: r.width / 2 - 260, y: r.y + r.height - 84, width: 520, height: 64 });
    this.overlays.status.show(false); this.toasting = true;
    clearTimeout(this.toastTimer);
    this.toastTimer = setTimeout(() => { this.toasting = false; if (!this.dead) this.overlays.status.hide(); }, 2800);
  }
  showStatus(text) {
    if (this.dead || this.toasting) return;
    if (!text) return this.overlays.status.hide();
    const r = this.activeRect();
    this.overlays.status.send('status', { text, dark: this.app.isDark() });
    this.overlays.status.place({ x: r.x + 4, y: r.y + r.height - 34, width: Math.min(620, r.width * 0.6), height: 32 });
    if (!this.overlays.status.visible) this.overlays.status.show(false);
  }

  // ---------- Suche in der Seite ----------
  openFind() {
    if (!this.active?.wc) return;
    const o = this.overlays.find;
    if (!o.visible) { o.show(true); this.layout(); } else o.view.webContents.focus();
    o.send('find-open', { dark: this.app.isDark() });
  }
  find(text, { forward = true, next = false } = {}) {
    const wc = this.active?.wc; if (!wc) return;
    if (!text) { wc.stopFindInPage('clearSelection'); this.overlays.find.send('found', { n: 0, of: 0 }); return; }
    wc.findInPage(text, { forward, findNext: !next });
  }
  closeFind(focus = true) {
    if (!this.overlays.find.visible) return;
    this.overlays.find.hide();
    for (const t of this.tabs) t.wc?.stopFindInPage('keepSelection');
    if (focus) this.active?.wc?.focus();
  }

  // ---------- Befehle aus der Oberfläche ----------
  command(name, a, b) {
    const t = this.active;
    switch (name) {
      case 'select': return this.select(this.tab(a));
      case 'close': return this.closeTab(this.tab(a));
      case 'new-tab': return void this.newTab();
      case 'move': return this.moveTab(a, b);
      case 'tab-menu': return this.tabMenu(a);
      case 'mute': { const x = this.tab(a)?.wc; if (x) { x.setAudioMuted(!x.isAudioMuted()); this.push(); } return; }
      case 'back': return this.back();
      case 'forward': return this.forward();
      case 'history-menu': return this.historyMenu(a);
      case 'reload': return t.loading ? t.wc?.stop() : t.reload(a);
      case 'home': return t.load('browse42://start/');
      case 'go': return this.go(a, b);
      case 'suggest': return this.suggest(a, b.box, b.grow);
      case 'suggest-close': return this.overlays.suggest.hide();
      case 'suggest-mark': return this.overlays.suggest.send('mark', a);
      case 'pick': { const it = this.lastItems?.[a]; return it && this.pick(it, b); }
      case 'ai': return this.panel.command(a, b);
      case 'focus-page': return t?.wc?.focus();
      case 'popover-size': return this.popoverSized(a);
      case 'reply': return this.reply(a);
      case 'find': return this.find(a, b);
      case 'find-close': return this.closeFind();
      case 'menu': return this.app.showMenu(this);
      case 'site-info': return this.app.siteInfo(this);
      case 'bookmark': return this.app.toggleBookmark(this);
      case 'bookmark-open': return b ? this.addTab({ url: a }, { background: true, after: t }) : (t.load(a), t.wc.focus());
      case 'bookmark-folder': return this.app.folderMenu(this, a);
      case 'bookmark-menu': return this.app.bookmarkMenu(this, a);
      case 'bookmark-overflow': return this.app.overflowMenu(this, a);
      case 'downloads': return this.app.downloads.popover(this);
      case 'download-action': return this.app.downloads.action(this, a, b);
      case 'show-page': this.closePopover(); return this.openInternal(a);
      case 'space-menu': return this.spaceMenu();
      case 'ratio': return this.setRatio(a);
      case 'read': return lesen.toggle(t);
      case 'zoom-reset': return t.zoom(0);
      case 'copy-address': return clipboard.writeText(t.url);
      case 'maximize': return this.win.isMaximized() ? this.win.unmaximize() : this.win.maximize();
      default: console.warn('Unbekannter Befehl', name);
    }
  }
  saveSoon() { this.app.saveSoon(); }
}

module.exports = { Win, MAC, SPACES };
