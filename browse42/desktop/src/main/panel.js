'use strict';
// Die Fläche rechts neben der Seite mit dem Gespräch. Das Gespräch liegt nur im Speicher und endet mit dem Fenster.
const path = require('node:path');
const crypto = require('node:crypto');
const { WebContentsView, Menu } = require('electron');
const { READ_PAGE, compose } = require('./thought');
const { isWeb, prettyUrl } = require('./urls');

class Panel {
  constructor(win) { this.win = win; this.open = false; this.turns = []; this.busy = false; this.error = null; this.withPage = true; this.selection = null; }
  get ai() { return this.win.app.thought; }
  width() { return this.open ? Math.round(Math.min(400, Math.max(300, this.win.win.getContentSize()[0] * 0.42))) : 0; }
  toggle(on = !this.open) {
    if (on === this.open) { if (on) this.focus(); return; }
    this.open = on;
    if (on && !this.view) this.create();
    this.view.setVisible(on);
    if (on) { this.win.win.contentView.addChildView(this.view, 0); this.focus(); } else { this.selection = null; this.send('quiet'); this.win.active?.wc?.focus(); }
    this.win.layout(); this.win.push(); this.push();
  }
  focus() { this.view.webContents.focus(); this.send('focus'); }
  create() {
    this.view = new WebContentsView({ webPreferences: { preload: path.join(__dirname, '../preload/ui.js'), sandbox: true, contextIsolation: true, spellcheck: true } });
    this.view.setBackgroundColor('#000000');
    const wc = this.view.webContents;
    this.win.app.uiByWc.set(wc.id, this.win);
    wc.on('will-navigate', (e) => e.preventDefault());
    wc.setWindowOpenHandler(() => ({ action: 'deny' }));
    wc.on('context-menu', (_e, p) => {
      const items = p.isEditable ? [{ role: 'cut', label: 'Ausschneiden' }, { role: 'copy', label: 'Kopieren' }, { role: 'paste', label: 'Einfügen' }] : p.selectionText.trim() ? [{ role: 'copy', label: 'Kopieren' }] : [];
      if (items.length) Menu.buildFromTemplate(items).popup({ window: this.win.win });
    });
    wc.once('did-finish-load', () => { this.ready = true; this.push(); this.send('focus'); });
    wc.loadURL('browse42://ui/denken.html');
  }
  send(...m) { if (this.ready && !this.view.webContents.isDestroyed()) this.view.webContents.send(...m); }
  page() { const t = this.win.active; return t && isWeb(t.url) && !t.failed ? { title: t.title || prettyUrl(t.url), icon: t.icon } : null; }
  push() {
    if (!this.open) return;
    this.send('think', { config: this.ai.config(), page: this.page(), withPage: this.withPage, selection: this.selection?.slice(0, 160) ?? null, turns: this.turns.map(({ me, text, note }) => ({ me, text, note })), busy: this.busy, error: this.error, mac: process.platform === 'darwin' });
  }
  pushSoon() { this.timer ??= setTimeout(() => { this.timer = null; this.push(); }, 50); }
  async readPage() {
    const t = this.win.active; if (!this.page() || !t.wc) return null;
    const read = t.wc.executeJavaScriptInIsolatedWorld(4242, [{ code: READ_PAGE }]).catch(() => null);
    return Promise.race([read, new Promise((r) => setTimeout(() => r(null), 5000))]);
  }
  /** Öffnet das Gespräch zu einer markierten Stelle. */
  about(text) { this.selection = text; this.toggle(true); this.push(); }
  async ask(question, { needPage = false } = {}) {
    question = String(question || '').trim().slice(0, 20000);
    if (!question || this.busy) return;
    this.busy = true; this.error = null;
    const stop = (this.stopper = new AbortController()), before = this.turns.length, selection = this.selection;
    const mine = { me: true, text: question, note: '' }; this.turns.push(mine); this.push();
    try {
      let page = null;
      if ((this.withPage || needPage) && this.page() && !selection) {
        page = await this.readPage();
        if (page?.pdf) throw Object.assign(new Error('PDF-Dateien kann ich noch nicht lesen. Markiere den Text und frag mich dazu.'), { friendly: true });
        if (needPage && !page?.text) throw Object.assign(new Error('Auf dieser Seite finde ich keinen Text.'), { friendly: true });
      }
      if (stop.signal.aborted) throw Object.assign(new Error('Abgebrochen.'), { friendly: true, aborted: true });
      const mark = page?.text ? crypto.createHash('sha1').update(page.url + '\n' + page.text).digest('hex') : null;
      mine.note = selection ? 'Zur markierten Stelle' : page?.text ? page.title || prettyUrl(page.url) : '';
      // Dieselbe Seite nicht bei jeder Frage noch einmal schicken.
      const known = mark && this.turns.slice(0, before).some((t) => t.mark === mark);
      mine.mark = mark; mine.content = compose(question, known || !page?.text ? null : page, selection);
      this.selection = null;
      const reply = { me: false, text: '' };
      const turns = this.turns.map((t) => ({ role: t.me ? 'user' : 'assistant', content: t.content ?? t.text }));
      this.turns.push(reply); this.push();
      reply.text = await this.ai.ask(turns, { signal: stop.signal, onText: (x) => { reply.text = x; this.pushSoon(); } });
      if (this.stopper === stop) this.send('answered', reply.text);
    } catch (e) {
      if (this.stopper !== stop) return; // Inzwischen läuft ein neues Gespräch
      const reply = this.turns[before + 1];
      if (e.aborted && reply?.text) reply.text += ' …'; // Angefangene Antwort stehen lassen
      else { this.turns.length = before; this.send('restore', question); if (selection) this.selection = selection; }
      if (!e.aborted) { if (!e.friendly) console.warn('Deep Thought:', e.message); this.error = { text: e.friendly ? e.message : 'Das hat nicht geklappt. Bitte noch einmal versuchen.', setup: !!e.setup }; }
    }
    if (this.stopper === stop) { this.busy = false; this.stopper = null; this.push(); }
  }
  stop() { this.stopper?.abort(); }
  clear() { const s = this.stopper; this.stopper = null; s?.abort(); this.busy = false; this.turns = []; this.error = null; this.selection = null; this.push(); }
  async command(name, a) {
    const ai = this.ai, safely = async (fn) => { try { return { ok: true, ...(await fn()) }; } catch (e) { return { error: e.friendly ? e.message : 'Das hat nicht geklappt.' }; } finally { this.win.app.windows.forEach((w) => w.panel.push()); } };
    switch (name) {
      case 'toggle': return this.toggle();
      case 'ask': return void this.ask(a.text, a);
      case 'stop': return this.stop();
      case 'clear': return this.clear();
      case 'with-page': this.withPage = !!a; return this.push();
      case 'drop-selection': this.selection = null; return this.push();
      case 'connect': return safely(() => ai.connect({ provider: String(a.provider), key: String(a.key || '').slice(0, 1000), url: String(a.url || '').slice(0, 500) }));
      case 'models': return safely(async () => ({ models: await ai.models(ai.config().provider) }));
      case 'model': return safely(() => ai.setModel(String(a).slice(0, 200)));
      case 'forget': return safely(() => ai.forget(String(a)));
      case 'voice': return safely(() => { if (a.key) ai.setKey(a.id, String(a.key).trim()); ai.save({ voice: ai.config().voices.some((v) => v.id === a.id) ? a.id : 'geraet' }); });
      case 'read-aloud': ai.save({ readAloud: !!a }); return this.push();
      case 'speak': return safely(() => ai.speak(String(a)));
      case 'open': if (isWeb(a)) this.win.addTab({ url: a }, { after: this.win.active }); return;
      case 'copy': require('electron').clipboard.writeText(String(a)); return this.win.toast('Kopiert');
    }
  }
  destroy() { this.stopper?.abort(); if (this.view && !this.view.webContents?.isDestroyed()) this.view.webContents?.close(); }
}
module.exports = { Panel };
