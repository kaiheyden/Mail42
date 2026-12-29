// Läuft in jeder Seite: erkennt Anmeldefelder und holt Dateien ab, die eine Seite selbst erzeugt (blob:).
// Passwörter kommen erst nach einem Tipp des Nutzers hinein.
(() => {
  const bridge = window.b42bruecke;
  if (!bridge || window !== window.top) return;
  const tell = (m) => bridge.postMessage(JSON.stringify(m));
  if (document.readyState === 'loading') addEventListener('DOMContentLoaded', () => tell({ t: 'bereit' }), { once: true }); else tell({ t: 'bereit' });
  const visible = (el) => { const r = el.getBoundingClientRect(); return r.width > 20 && r.height > 8; };
  const inputs = (root) => [...root.querySelectorAll('input')].filter((i) => !i.disabled && !i.readOnly);
  const isPass = (el) => el instanceof HTMLInputElement && el.type === 'password';
  const text = (el) => /^(text|email|tel|)$/.test(el.getAttribute('type') || '');
  const isUser = (el) => el instanceof HTMLInputElement && text(el) && (/username|email/.test(el.autocomplete) || /user|login|e-?mail|benutz|kennung|konto|kunden/i.test(`${el.name} ${el.id} ${el.placeholder} ${el.getAttribute('aria-label') || ''}`));
  const isNew = (el) => isPass(el) && (/new-password/.test(el.autocomplete) || inputs(el.form || document).filter((i) => isPass(i) && visible(i)).length > 1 || /neu|new|regist|signup|confirm|wiederhol/i.test(`${el.name} ${el.id}`));
  const userFor = (pass) => { const all = inputs(pass.form || document), before = all.slice(0, Math.max(0, all.indexOf(pass))).filter(text); return before.filter(isUser).pop() || before.filter(visible).pop() || null; };
  const field = (el) => isPass(el) || (isUser(el) && (inputs(el.form || document).some(isPass) || /username/.test(el.autocomplete)));
  const oneChar = (i) => i.maxLength === 1 && /^(text|tel|number|)$/.test(i.getAttribute('type') || '');
  const codeField = (el) => el instanceof HTMLInputElement && /^(text|tel|number|)$/.test(el.getAttribute('type') || '') && (/one-time-code/.test(el.autocomplete)
    || /\b(otp|totp|2fa|mfa|tan)\b|one.?time|passcode|(verif\w*|security|auth\w*|login|sms|e?mail|sicherheits|best(ä|ae)tigungs|einmal|anmelde)[ _-]?(code|pin)|code eingeben|enter.{0,12}code/i.test(`${el.name} ${el.id} ${el.placeholder} ${el.getAttribute('aria-label') || ''} ${el.labels && el.labels[0] ? el.labels[0].textContent.slice(0, 80) : ''}`.replace(/([a-z])([A-Z])/g, '$1 $2')));
  let target = null, codeTarget = null, lastUser = '', sent = '';
  addEventListener('focusin', (e) => {
    if (field(e.target) && visible(e.target)) { target = e.target; tell({ t: 'offer', fresh: isNew(target) && !target.value }); }
    else if (codeField(e.target) && visible(e.target) && !e.target.value) { codeTarget = e.target; tell({ t: 'code' }); }
  }, true);
  addEventListener('focusout', (e) => { if (e.target === target || e.target === codeTarget) tell({ t: 'hide' }); }, true);
  const set = (el, v) => { Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, v); for (const t of ['input', 'change']) el.dispatchEvent(new Event(t, { bubbles: true })); };
  bridge.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.blob) return blob(m.blob, m.name);
    if (m.code) {
      if (!codeTarget || !codeTarget.isConnected) return;
      const row = inputs(codeTarget.form || document).filter(oneChar);
      if (oneChar(codeTarget) && row.length >= m.code.length) [...m.code].forEach((c, i) => set(row[i], c)); else set(codeTarget, m.code);
      return;
    }
    if (!target || !target.isConnected) return;
    const root = target.form || document;
    if (m.fresh) { inputs(root).filter((i) => isPass(i) && visible(i) && !/current-password/.test(i.autocomplete)).forEach((i) => set(i, m.password)); return; }
    const pass = isPass(target) ? target : inputs(root).find(isPass), user = isPass(target) ? userFor(target) : target;
    if (user && m.username) { set(user, m.username); lastUser = m.username; }
    if (pass) set(pass, m.password);
  };
  const capture = (root) => {
    const f = inputs(root), user = f.filter(isUser).find((i) => i.value), passes = f.filter((i) => isPass(i) && i.value);
    if (user) lastUser = user.value;
    if (!passes.length) { if (user) tell({ t: 'user', username: user.value }); return; }
    const username = (userFor(passes[0]) || {}).value || lastUser, password = passes[passes.length - 1].value;
    if (username + '\n' + password === sent) return;
    sent = username + '\n' + password; tell({ t: 'submit', username, password });
  };
  addEventListener('submit', (e) => capture(e.target), true);
  addEventListener('keydown', (e) => { if (e.key === 'Enter' && field(e.target)) capture(e.target.form || document); }, true);
  addEventListener('click', (e) => { const b = e.target.closest && e.target.closest('button, input[type=submit], [role=button], a'); if (b && inputs(document).some((i) => isPass(i) && i.value)) capture(b.closest('form') || document); }, true);
  // Der Name aus „download“ kommt bei Android nicht an, und viele Seiten geben die Datei gleich nach dem Klick wieder frei.
  const files = new Map();
  const keep = (a) => {
    if (!a || !a.hasAttribute('download') || !a.href.startsWith('blob:')) return;
    const f = { name: a.download, data: fetch(a.href).then((r) => r.blob()) }; f.data.catch(() => {}); files.set(a.href, f); setTimeout(() => files.delete(a.href), 60000);
  };
  addEventListener('click', (e) => keep(e.composedPath().find((n) => n instanceof HTMLAnchorElement)), true);
  for (const k of ['click', 'dispatchEvent']) { // auch Links, die gar nicht in der Seite hängen
    const old = HTMLElement.prototype[k];
    HTMLAnchorElement.prototype[k] = { [k](...x) { if (!this.isConnected && (k === 'click' || (x[0] && x[0].type === 'click'))) keep(this); return old.apply(this, x); } }[k];
  }
  async function blob(url, name) {
    try {
      const f = files.get(url); if (f && f.name) name = f.name;
      const b = await (f ? f.data : fetch(url).then((r) => r.blob())); if (b.size > 40e6) return tell({ t: 'blob', error: 1 });
      const r = new FileReader(); r.onload = () => tell({ t: 'blob', name, type: b.type, data: r.result.split(',')[1] || '' }); r.readAsDataURL(b);
    } catch (e) { tell({ t: 'blob', error: 1 }); }
  }
})();
