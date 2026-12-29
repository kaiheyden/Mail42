'use strict';
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { execFile } = require('node:child_process');
const { app, shell, dialog } = require('electron');

/** Freier Dateiname im Zielordner: „Bericht.pdf“, „Bericht (1).pdf“ … */
function freePath(dir, name, taken = new Set()) {
  // eslint-disable-next-line no-control-regex
  const clean = path.basename(name.replace(/[\\/:*?"<>|\u0000-\u001f\u202a-\u202e\u2066-\u2069]/g, '_')).replace(/^\.+/, '').slice(-180) || 'Download';
  const ext = /\.tar\.\w+$/i.exec(clean)?.[0] ?? path.extname(clean), base = clean.slice(0, clean.length - ext.length);
  for (let i = 0; ; i++) {
    const p = path.join(dir, i ? `${base} (${i})${ext}` : clean);
    if (!taken.has(p) && !fs.existsSync(p)) return p;
  }
}

/** Herkunft vermerken, damit Mac und Windows vor Programmen aus dem Netz warnen, wie bei Chrome. */
function markOrigin(file, url, privateWindow) {
  if (process.platform === 'darwin') {
    const value = `0081;${Math.floor(Date.now() / 1000).toString(16)};Browse42;${crypto.randomUUID().toUpperCase()}`;
    execFile('/usr/bin/xattr', ['-w', 'com.apple.quarantine', value, file], () => {});
  } else if (process.platform === 'win32') {
    const host = !privateWindow && /^https?:/.test(url) ? `HostUrl=${url.replace(/[\r\n]/g, '')}\r\n` : '';
    fs.writeFile(file + ':Zone.Identifier', `[ZoneTransfer]\r\nZoneId=3\r\n${host}`, () => {});
  }
}

class Downloads {
  constructor(browser) { this.app = browser; this.active = []; this.n = 0; }

  attach(session, isPrivate) {
    session.on('will-download', (_e, item, wc) => {
      const win = this.app.tabsByWc.get(wc?.id)?.win ?? this.app.current();
      const dir = this.app.store.get('downloadDir') || app.getPath('downloads');
      const d = { id: 'a' + ++this.n, item, url: item.getURL(), name: item.getFilename(), state: 'progress', isPrivate, at: Date.now(), received: 0, total: item.getTotalBytes(), speed: 0, tick: Date.now() };
      try { fs.mkdirSync(dir, { recursive: true }); } catch { /* Fehler meldet Chromium beim Schreiben */ }
      const target = freePath(dir, d.name, new Set(this.active.filter((x) => x.state === 'progress').map((x) => x.file)));
      if (this.app.store.get('askDownload')) item.setSaveDialogOptions({ defaultPath: target });
      else { item.setSavePath(target); d.file = target; }
      this.active.unshift(d);
      // Ein Tab, der nur für den Download aufging, schließt sich wieder.
      const tab = this.app.tabsByWc.get(wc?.id);
      if (tab && tab.opener && wc.navigationHistory.length() <= 1 && !wc.getURL()) setTimeout(() => tab.win.removeTab(tab), 100);
      item.on('updated', (_x, state) => {
        const now = Date.now(), got = item.getReceivedBytes();
        if (now - d.tick > 500) { d.speed = ((got - d.received) / (now - d.tick)) * 1000; d.received = got; d.tick = now; }
        d.total = item.getTotalBytes(); d.file = item.getSavePath() || d.file; d.name = d.file ? path.basename(d.file) : d.name;
        d.paused = item.isPaused(); d.interrupted = state === 'interrupted';
        this.changed();
      });
      item.once('done', (_x, state) => {
        d.file = item.getSavePath() || d.file; d.received = item.getReceivedBytes(); d.state = state === 'completed' ? 'done' : state === 'cancelled' ? 'cancelled' : 'failed'; d.speed = 0;
        if (d.file) d.name = path.basename(d.file);
        if (d.state === 'done') {
          markOrigin(d.file, d.url, isPrivate);
          if (process.platform === 'darwin') app.dock?.downloadFinished(d.file);
        }
        if (d.state === 'cancelled' && !d.file) this.active = this.active.filter((x) => x !== d);
        else if (!isPrivate && d.state !== 'cancelled') d.row = this.app.store.addDownload({ url: d.url, file: d.file, size: d.received, state: d.state, at: d.at });
        d.item = null;
        this.changed();
      });
      this.changed();
      if (win && !this.app.store.get('askDownload')) this.popover(win, false);
    });
  }
  visible(win) { return this.active.filter((d) => win.isPrivate || !d.isPrivate); }
  view(d) {
    return { id: d.id, name: d.name, state: d.state, received: d.item ? d.item.getReceivedBytes() : d.received, total: d.total, speed: d.speed, paused: !!d.paused, interrupted: !!d.interrupted, exists: d.state !== 'done' || fs.existsSync(d.file) };
  }
  summary(win) {
    const list = this.visible(win), run = list.filter((d) => d.state === 'progress');
    const total = run.reduce((s, d) => s + d.total, 0), got = run.reduce((s, d) => s + (d.item?.getReceivedBytes() ?? 0), 0);
    return { any: list.length > 0, running: run.length, progress: total ? got / total : run.length ? -1 : 1 };
  }
  changed() {
    if (this.timer) return;
    this.timer = setTimeout(() => {
      this.timer = null;
      for (const w of this.app.windows) { w.push(); w.updatePopover('downloads', this.popoverData(w)); }
      this.app.notifyPages('downloads');
    }, 200);
  }
  popoverData(win) { return { items: this.visible(win).slice(0, 6).map((d) => this.view(d)) }; }
  popover(win, focus = true) { win.ask('downloads', this.popoverData(win), { anchor: 'right', focus }); }

  all(isPrivate) {
    const live = this.active.filter((d) => (isPrivate || !d.isPrivate)).map((d) => ({ ...this.view(d), url: d.url, at: d.at, row: d.row }));
    const rows = new Set(live.map((d) => d.row));
    return [...live, ...this.app.store.downloads().filter((r) => !rows.has(r.id)).map((r) => ({ id: 'r' + r.id, name: path.basename(r.file), state: r.state, received: r.size, total: r.size, url: r.url, at: r.at, exists: fs.existsSync(r.file) }))];
  }
  find(id) {
    const d = this.active.find((x) => x.id === id);
    if (d) return d;
    const r = this.app.store.downloads().find((x) => 'r' + x.id === id);
    return r && { id, file: r.file, url: r.url, state: r.state, row: r.id };
  }
  async action(win, id, what) {
    const d = this.find(id); if (!d) return;
    if (what === 'open' && d.state === 'done') { const err = await shell.openPath(d.file); if (err) win?.toast('Die Datei lässt sich nicht öffnen.'); }
    if (what === 'show') { if (fs.existsSync(d.file)) shell.showItemInFolder(d.file); else win?.toast('Die Datei gibt es nicht mehr.'); }
    if (what === 'pause') d.item?.pause();
    if (what === 'resume') d.item?.resume();
    if (what === 'cancel') d.item?.cancel();
    if (what === 'retry') win?.active?.wc?.downloadURL(d.url);
    if (what === 'remove' || what === 'retry') {
      if (d.item) return;
      this.active = this.active.filter((x) => x !== d);
      if (d.row) this.app.store.removeDownload(d.row);
    }
    this.changed();
  }
  clear(isPrivate) { this.active = this.active.filter((d) => d.item || (d.isPrivate && !isPrivate)); if (!isPrivate) this.app.store.clearDownloads(); this.changed(); }
  dropPrivate() { for (const d of this.active) if (d.isPrivate) d.item?.cancel(); this.active = this.active.filter((d) => !d.isPrivate); }
  running() { return this.active.filter((d) => d.state === 'progress').length; }
  async confirmQuit() {
    const n = this.running(); if (!n) return true;
    const r = await dialog.showMessageBox({ type: 'question', buttons: ['Weiter laden', 'Trotzdem beenden'], defaultId: 0, cancelId: 0, message: n > 1 ? `${n} Downloads laufen noch` : 'Ein Download läuft noch', detail: 'Beim Beenden wird er abgebrochen.' });
    return r.response === 1;
  }
}

module.exports = { Downloads, freePath };
