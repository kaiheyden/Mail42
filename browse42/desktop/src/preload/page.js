'use strict';
// Läuft abgeschottet neben jeder Seite. Nur die eigenen Seiten (browse42://) bekommen eine Verbindung zum Browser,
// und der Hauptprozess prüft den Absender bei jedem Aufruf noch einmal.
const { contextBridge, ipcRenderer } = require('electron');

if (location.protocol === 'browse42:') {
  contextBridge.exposeInMainWorld('b42', {
    call: (name, ...args) => ipcRenderer.invoke('page', name, ...args),
    on: (channel, fn) => ipcRenderer.on('page:' + channel, (_e, data) => fn(data)),
  });
} else if (/^https?:$/.test(location.protocol)) {
  webPage();
}

function webPage() {
  // Der Lesemodus läuft in derselben abgeschotteten Welt und meldet sich hierüber.
  globalThis.__b42host = { save: (v) => ipcRenderer.send('lesen', 'save', v), closed: () => ipcRenderer.send('lesen', 'closed') };
  // ---------- Passwörter ----------
  const visible = (el) => { const r = el.getBoundingClientRect(); return r.width > 20 && r.height > 8 && getComputedStyle(el).visibility !== 'hidden'; };
  const inputs = (root) => [...root.querySelectorAll('input')].filter((i) => !i.disabled && !i.readOnly);
  const isPass = (el) => el instanceof HTMLInputElement && el.type === 'password';
  const isNewPass = (el) => isPass(el) && (/new-password/.test(el.autocomplete) || inputs(el.form || document).filter((i) => isPass(i) && visible(i)).length > 1 || /neu|new|regist|signup|confirm|wiederhol/i.test(`${el.name} ${el.id}`));
  const isUser = (el) => el instanceof HTMLInputElement && /^(text|email|tel|)$/.test(el.getAttribute('type') || '')
    && (/username|email/.test(el.autocomplete) || /user|login|e-?mail|benutz|kennung|konto|kunden/i.test(`${el.name} ${el.id} ${el.placeholder} ${el.getAttribute('aria-label') || ''}`));
  const userFor = (pass) => {
    const all = inputs(pass.form || document), i = all.indexOf(pass);
    const before = all.slice(0, i < 0 ? undefined : i).filter((x) => /^(text|email|tel|)$/.test(x.getAttribute('type') || ''));
    return before.filter(isUser).pop() || before.filter(visible).pop() || all.find((x) => /username/.test(x.autocomplete)) || null;
  };
  let target = null, lastUser = '';
  const rect = (el) => { const r = el.getBoundingClientRect(); return { x: r.x, y: r.y, width: r.width, height: r.height }; };
  const loginField = (el) => isPass(el) || (isUser(el) && (inputs(el.form || document).some(isPass) || /username/.test(el.autocomplete)));
  const offer = (el) => {
    if (!loginField(el) || !visible(el)) return;
    target = el;
    ipcRenderer.send('pw', 'offer', { rect: rect(el), fresh: isNewPass(el), empty: !el.value });
  };
  addEventListener('focusin', (e) => { if (e.isTrusted) offer(e.target); }, true);
  addEventListener('click', (e) => { if (e.isTrusted && e.target === document.activeElement && !e.target.value) offer(e.target); }, true);
  addEventListener('input', (e) => { if (e.isTrusted && e.target === target) ipcRenderer.send('pw', 'hide'); }, true);
  const set = (el, value) => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, value);
    for (const type of ['input', 'change']) el.dispatchEvent(new Event(type, { bubbles: true }));
  };
  ipcRenderer.on('pw-fill', (_e, { username, password, fresh }) => {
    if (!target?.isConnected) return;
    const root = target.form || document;
    if (fresh) { inputs(root).filter((i) => isPass(i) && visible(i) && !/current-password/.test(i.autocomplete)).forEach((i) => set(i, password)); return; }
    const pass = isPass(target) ? target : inputs(root).find((i) => isPass(i));
    const user = isPass(target) ? userFor(target) : target;
    if (user && username) { set(user, username); lastUser = username; }
    if (pass) set(pass, password);
  });
  // ---------- Anmeldecodes ----------
  const oneChar = (i) => i.maxLength === 1 && /^(text|tel|number|)$/.test(i.getAttribute('type') || '');
  const codeField = (el) => el instanceof HTMLInputElement && /^(text|tel|number|)$/.test(el.getAttribute('type') || '') && (/one-time-code/.test(el.autocomplete)
    || /\b(otp|totp|2fa|mfa|tan)\b|one.?time|passcode|(verif\w*|security|auth\w*|login|sms|e?mail|sicherheits|best(ä|ae)tigungs|einmal|anmelde)[ _-]?(code|pin)|code eingeben|enter.{0,12}code/i.test(`${el.name} ${el.id} ${el.placeholder} ${el.getAttribute('aria-label') || ''} ${el.labels?.[0]?.textContent.slice(0, 80) || ''}`.replace(/([a-z])([A-Z])/g, '$1 $2')));
  let codeTarget = null;
  const offerCode = (el) => { if (!codeField(el) || loginField(el) || !visible(el) || el.value) return; codeTarget = el; ipcRenderer.send('pw', 'code', { rect: rect(el) }); };
  addEventListener('focusin', (e) => { if (e.isTrusted) offerCode(e.target); }, true);
  addEventListener('click', (e) => { if (e.isTrusted && e.target === document.activeElement) offerCode(e.target); }, true);
  addEventListener('input', (e) => { if (e.isTrusted && e.target === codeTarget) ipcRenderer.send('pw', 'hide'); }, true);
  ipcRenderer.on('code-fill', (_e, code) => {
    if (!codeTarget?.isConnected) return;
    const row = inputs(codeTarget.form || document).filter(oneChar);
    if (oneChar(codeTarget) && row.length >= code.length) [...code].forEach((c, i) => set(row[i], c)); else set(codeTarget, code);
  });
  // Anmeldung erkannt: Zugang merken, der Browser fragt danach, ob er gespeichert werden soll.
  let sent = '';
  const capture = (root) => {
    const fields = inputs(root);
    const user = fields.filter(isUser).find((i) => i.value) || null;
    if (user) lastUser = user.value;
    const passes = fields.filter((i) => isPass(i) && i.value);
    if (!passes.length) { if (user) ipcRenderer.send('pw', 'user', { username: user.value }); return; }
    const pass = passes.length > 1 ? passes[passes.length - 1] : passes[0];
    const username = userFor(passes[0])?.value || lastUser;
    const key = username + '\n' + pass.value;
    if (key === sent) return;
    sent = key;
    ipcRenderer.send('pw', 'submit', { username, password: pass.value });
  };
  addEventListener('submit', (e) => capture(e.target), true);
  addEventListener('keydown', (e) => { if (e.isTrusted && e.key === 'Enter' && e.target instanceof HTMLInputElement && loginField(e.target)) capture(e.target.form || document); }, true);
  addEventListener('click', (e) => {
    if (!e.isTrusted) return;
    const b = e.target.closest?.('button, input[type=submit], [role=button], a');
    if (b && inputs(document).some((i) => isPass(i) && i.value)) capture(b.closest('form') || document);
  }, true);

  // ---------- Zwei Finger wischen: zurück und vor (Mac) ----------
  if (navigator.platform.startsWith('Mac')) {
    let sum = 0, last = 0, done = false, start = 0;
    const scrolls = (el, dx) => {
      for (; el && el !== document; el = el.parentNode || el.host) {
        if (!(el instanceof Element)) continue;
        const root = el === document.documentElement || el === document.body;
        const max = el.scrollWidth - el.clientWidth;
        if (max > 1 && (root || /auto|scroll/.test(getComputedStyle(el).overflowX)) && (dx < 0 ? el.scrollLeft > 0 : el.scrollLeft < max - 1)) return true;
      }
      return false;
    };
    addEventListener('wheel', (e) => {
      const now = performance.now();
      if (now - last > 140) { sum = 0; done = false; start = now; }
      last = now;
      if (done || e.ctrlKey || e.defaultPrevented) return;
      if (Math.abs(e.deltaX) < Math.abs(e.deltaY) * 1.6) { if (Math.abs(e.deltaY) > 4) { sum = 0; done = true; } return; }
      if (scrolls(e.target, e.deltaX)) { done = true; return; }
      sum += e.deltaX;
      if (Math.abs(sum) > 260 && now - start < 900) { done = true; ipcRenderer.send('swipe', sum < 0 ? 'back' : 'forward'); }
    }, { passive: true });
  }
}
