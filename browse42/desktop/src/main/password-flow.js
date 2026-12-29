'use strict';
// Verbindet Anmeldefelder auf Webseiten mit dem Passwortspeicher. Eine Seite erfährt nie, ob oder welche Zugänge
// es gibt: Passwörter gehen erst nach einem Klick des Nutzers hinein. Die Adresse kommt immer von Chromium, nie von der Seite.
const { generatePassword } = require('./passwords');
const { hostOf, isWeb } = require('./urls');

class PasswordFlow {
  constructor(app) { this.app = app; this.pending = new Map(); this.users = new Map(); }

  message(event, name, data = {}) {
    const tab = this.app.tabsByWc.get(event.sender.id);
    if (!tab || event.senderFrame !== event.sender.mainFrame) return;
    const url = event.senderFrame.url;
    if (!isWeb(url)) return;
    if (name === 'offer') return this.offer(tab, url, data);
    if (name === 'hide') return tab.win.closePopover(['pw', 'code']);
    if (name === 'code') return this.code(tab, url, data);
    if (name === 'user' && typeof data.username === 'string') return void this.users.set(tab.id, { host: hostOf(url), username: data.username.slice(0, 300) });
    if (name === 'submit' && typeof data.password === 'string') return this.submitted(tab, url, data);
  }
  async offer(tab, url, { rect, fresh, empty }) {
    if (tab !== tab.win.active || !rect || !this.app.passwords.available()) return;
    const list = this.app.passwords.matches(url).slice(0, 8);
    const canSuggest = fresh && empty && this.app.store.get('savePasswords') && !tab.win.isPrivate;
    if (!list.length && !canSuggest) return;
    const suggestion = canSuggest ? generatePassword() : null;
    const z = tab.wc.getZoomFactor(), c = tab.win.contentRect();
    const at = { x: c.x + rect.x * z - 14, y: c.y + (rect.y + rect.height) * z - 6, above: c.y + rect.y * z + 8 };
    const answer = await tab.win.ask('pw', { list: list.map(({ id, username, host, other, icon }) => ({ id, username, host, other, icon })), suggestion }, { at, focus: false, tab });
    const wc = tab.wc;
    if (!answer || !wc || hostOf(wc.mainFrame.url) !== hostOf(url) || !isWeb(wc.mainFrame.url)) return;
    if (answer.manage) return tab.win.openInternal('passwoerter');
    const hit = list.find((e) => e.id === answer.id);
    if (hit && this.app.store.get('lockFill') && !(await this.app.unlock(`Passwort für ${hit.host} einsetzen`))) return;
    // Während der Abfrage kann die Seite gewechselt haben.
    if (tab.gone || tab.wc !== wc || hostOf(wc.mainFrame.url) !== hostOf(url) || !isWeb(wc.mainFrame.url)) return;
    wc.focus();
    if (answer.suggestion) return wc.mainFrame.send('pw-fill', { password: suggestion, fresh: true });
    if (hit) { const { username, password } = this.app.passwords.reveal(hit.id); wc.mainFrame.send('pw-fill', { username, password }); }
  }
  /** Feld für einen Anmeldecode. Ins Postfach schaut Browse42 erst nach dem Klick, und nur Codes vom passenden Absender kommen auf die Seite. */
  async code(tab, url, { rect }) {
    if (tab !== tab.win.active || !rect || !this.app.sync.on || tab.waitsCode || !url.startsWith('https:') && !process.env.BROWSE42_TEST) return;
    const z = tab.wc.getZoomFactor(), c = tab.win.contentRect(), wc = tab.wc;
    const answer = await tab.win.ask('code', {}, { at: { x: c.x + rect.x * z - 14, y: c.y + (rect.y + rect.height) * z - 6, above: c.y + rect.y * z + 8 }, focus: false, tab });
    const here = () => !tab.gone && tab.wc === wc && !wc.isDestroyed() && isWeb(wc.mainFrame.url) && hostOf(wc.mainFrame.url) === hostOf(url);
    if (!answer?.fetch || !here()) return;
    tab.waitsCode = true; tab.win.toast('Ich schaue in dein Postfach …');
    try {
      const r = await this.app.sync.mailCode(url, here); if (!here()) return;
      if (r?.code) { wc.mainFrame.send('code-fill', r.code); tab.win.toast(`Code von ${r.from} eingesetzt`); }
      else tab.win.toast(r?.other ? `Der neueste Code kam von ${r.other} und gehört nicht zu dieser Seite` : 'In den letzten Mails ist kein Code');
    } catch { if (here()) tab.win.toast('Dein Postfach ist gerade nicht erreichbar'); } finally { tab.waitsCode = false; }
  }
  submitted(tab, url, { username, password }) {
    if (tab.win.isPrivate || !this.app.store.get('savePasswords') || !this.app.passwords.available() || !password || password.length > 1000) return;
    const origin = new URL(url).origin;
    if (this.app.store.get('neverSave').includes(origin)) return;
    const earlier = this.users.get(tab.id);
    if (!username && earlier && earlier.host === hostOf(url)) username = earlier.username;
    clearTimeout(this.pending.get(tab.id)?.timer);
    // Erst fragen, wenn die Seite weitergeht (oder nach kurzer Zeit bei Seiten, die ohne Neuladen anmelden).
    const entry = { origin, url, username: String(username || '').slice(0, 300), password };
    entry.timer = setTimeout(() => this.ask(tab), 2500);
    this.pending.set(tab.id, entry);
  }
  navigated(tab) {
    const p = this.pending.get(tab.id);
    if (p) { clearTimeout(p.timer); p.timer = setTimeout(() => this.ask(tab), 700); }
  }
  async ask(tab) {
    const p = this.pending.get(tab.id);
    this.pending.delete(tab.id);
    if (!p || tab.gone || tab !== tab.win.active) return;
    const c = this.app.passwords.compare(p.url, p.username, p.password);
    if (c.action === 'none') return;
    const username = p.username || c.username || '';
    const r = await tab.win.ask('save-password', { host: hostOf(p.url).replace(/^www\./, ''), username, update: c.action === 'update' }, { anchor: 'right', sticky: true, focus: false, tab });
    if (r?.never) this.app.store.set('neverSave', [...this.app.store.get('neverSave'), p.origin]);
    if (!r?.save) return;
    try {
      this.app.passwords.save({ origin: c.origin || p.origin, username: c.action === 'update' ? c.username : String(r.username ?? username), password: p.password });
      tab.win.toast('Passwort gespeichert');
      this.app.notifyPages('passwords');
    } catch (e) { tab.win.toast(e.message); }
  }
}

module.exports = { PasswordFlow };
