'use strict';
// Schutz vor Werbung und Trackern (Filterlisten von Ghostery/EasyList). Die Listen kommen beim ersten Start
// aus dem Netz, liegen danach auf der Platte und werden wöchentlich erneuert.
const fs = require('node:fs');
const path = require('node:path');
const { app, ipcMain, net } = require('electron');
const { FiltersEngine, Request } = require('@ghostery/adblocker');
const { getDomain } = require('tldts');
const { hostOf, isWeb, siteOf } = require('./urls');

const PRELOAD = path.join(path.dirname(require.resolve('@ghostery/adblocker-electron-preload')), 'index.cjs');
const WEEK = 7 * 864e5;

class AdBlock {
  constructor({ file, isOn, tabFor }) {
    this.file = file; this.isOn = isOn; this.tabFor = tabFor; this.engine = null;
    ipcMain.handle('@ghostery/adblocker/inject-cosmetic-filters', (e, url, msg) => this.cosmetics(e, url, msg));
    ipcMain.handle('@ghostery/adblocker/is-mutation-observer-enabled', (e) => this.activeFor(this.pageOf(e.senderFrame)));
  }
  async load() {
    let fresh = false;
    try {
      this.engine = FiltersEngine.deserialize(new Uint8Array(await fs.promises.readFile(this.file)));
      fresh = Date.now() - (await fs.promises.stat(this.file)).mtimeMs < WEEK;
    } catch { /* erster Start oder neues Format */ }
    if (!fresh) await this.refresh();
    this.timer = setInterval(() => this.refresh(), WEEK / 7);
    this.timer.unref?.();
  }
  async refresh() {
    try { if (this.engine && Date.now() - fs.statSync(this.file).mtimeMs < WEEK) return; } catch { /* neu laden */ }
    try {
      const engine = await FiltersEngine.fromPrebuiltAdsAndTracking((url, o) => net.fetch(url, o));
      await fs.promises.writeFile(this.file + '.neu', engine.serialize());
      await fs.promises.rename(this.file + '.neu', this.file);
      this.engine = engine;
    } catch (e) {
      console.warn('Filterlisten nicht geladen:', e.message);
      if (!this.engine && app.isReady()) setTimeout(() => this.refresh(), 60000).unref?.();
    }
  }
  useRules(text) { this.engine = FiltersEngine.parse(text); }
  pageOf(frame) { try { return frame?.top?.url || frame?.url || ''; } catch { return ''; } }
  activeFor(page) { return !!this.engine && isWeb(page) && this.isOn(siteOf(page)); }

  /** Entscheidet über eine Anfrage: undefined = durchlassen, sonst Antwort für webRequest. */
  decide(details) {
    if (details.resourceType === 'mainFrame' || !this.engine || !/^(https?|wss?):/i.test(details.url)) return undefined;
    const page = this.pageOf(details.frame) || details.webContents?.getURL() || details.referrer;
    if (!this.activeFor(page)) return undefined;
    const request = Request.fromRawDetails({ requestId: String(details.id), sourceUrl: page, type: details.resourceType || 'other', url: details.url });
    if (request.type === 'other') request.guessTypeOfRequest();
    const { redirect, match } = this.engine.match(request);
    if (!redirect && !match) return undefined;
    this.tabFor(details.webContentsId)?.countBlocked();
    return redirect ? { redirectURL: redirect.dataUrl } : { cancel: true };
  }
  async cosmetics(event, url, msg) {
    const page = this.pageOf(event.senderFrame);
    if (!this.activeFor(page)) return;
    const first = msg === undefined;
    const { active, styles, scripts } = this.engine.getCosmeticsFilters({
      url, hostname: hostOf(url), domain: getDomain(url) || '', classes: msg?.classes, hrefs: msg?.hrefs, ids: msg?.ids,
      getBaseRules: first, getInjectionRules: first, getExtendedRules: false, getRulesFromHostname: first, getRulesFromDOM: !first,
      callerContext: {},
    });
    if (active === false) return;
    if (styles) event.sender.insertCSS(styles, { cssOrigin: 'user' }).catch(() => {});
    for (const s of scripts) event.senderFrame?.executeJavaScript(s, true).catch(() => {});
  }
  attach(session) {
    session.registerPreloadScript({ type: 'frame', filePath: PRELOAD });
    session.webRequest.onBeforeRequest({ urls: ['<all_urls>'] }, (details, cb) => {
      let r;
      try { r = this.decide(details); } catch (e) { console.warn('Filter:', e.message); }
      cb(r || {});
    });
  }
}

module.exports = { AdBlock };
