'use strict';
const $ = (id) => document.getElementById(id);
const ai = (name, a) => window.ui.cmd('ai', name, a);
let S = null, setup = false, spoken = false, player = null, run = 0;
ICONS.voice = ICONS.sound; ICONS.send = '<path d="M8 13V3.500M3.800 7.500 8 3.300l4.200 4.200"/>'; ICONS.stop = '<rect x="4.500" y="4.500" width="7" height="7" rx="1.200" fill="currentColor"/>'; ICONS.fresh = '<path d="M12.800 8.600v3.100c0 .9-.7 1.600-1.600 1.600H4.300c-.9 0-1.600-.7-1.600-1.600V4.800c0-.9.700-1.600 1.600-1.600h3.100M6.500 9.500l.4-1.900 5.300-5.300 1.500 1.500-5.300 5.300z"/>'; ICONS.quote = '<path d="M3 4h10M3 7h10M3 10h6"/>';
const ib = (ic, title, onclick, on) => h('button.ib' + (on ? '.on' : ''), { title, 'aria-label': title, onclick }, icon(ic));

// ---------- Antworten schön zeigen. Alles wird als Text eingesetzt, nie als HTML. ----------
function inline(el, text) {
  for (const part of text.split(/(\*\*[^*\n]+\*\*|`[^`\n]+`)/)) {
    if (/^\*\*.+\*\*$/.test(part)) el.append(h('b', {}, part.slice(2, -2))); else if (/^`.+`$/.test(part)) el.append(h('code', {}, part.slice(1, -1))); else if (part) el.append(part);
  }
  return el;
}
function rich(text) {
  const out = []; let list = null, para = null, code = null;
  for (const l of text.split('\n')) {
    if (/^\s*```/.test(l)) { if (code) code = null; else { code = h('code'); out.push(h('pre', {}, code)); list = para = null; } continue; }
    if (code) { code.append(l + '\n'); continue; }
    const item = /^\s*(?:([-*•])|(\d+)[.)])\s+(.*)$/.exec(l), title = /^#{1,6}\s+(.*)$/.exec(l);
    if (item) { const tag = item[1] ? 'ul' : 'ol'; if (list?.tagName.toLowerCase() !== tag) out.push((list = h(tag, tag === 'ol' ? { start: Number(item[2]) } : {}))); list.append(inline(h('li'), item[3])); para = null; }
    else if (title) { out.push(h('p', {}, inline(h('b'), title[1].replace(/\*\*/g, '')))); list = para = null; }
    else if (!l.trim() || /^\s*---+\s*$/.test(l)) { para = null; if (!l.trim()) continue; list = null; }
    else if (para) { para.append(h('br')); inline(para, l); } else { list = null; out.push((para = inline(h('p'), l))); }
  }
  return out;
}

// ---------- Vorlesen ----------
function quiet() { run++; spoken = false; if (player) { player.pause(); URL.revokeObjectURL(player.src); player = null; } speechSynthesis.cancel(); if (S) drawTools(); }
async function speak(text) {
  if (spoken) return quiet();
  const mine = ++run; spoken = true; drawTools();
  const r = await ai('speak', text); if (mine !== run) return;
  if (r.error) { quiet(); S.error = { text: r.error }; return draw(); }
  if (r.mp3) { player = new Audio(URL.createObjectURL(new Blob([r.mp3], { type: 'audio/mpeg' }))); player.onended = quiet; player.onerror = quiet; player.play().catch(quiet); return; }
  if (!r.say) return quiet();
  // Lange Texte satzweise, sonst bricht die Stimme des Systems mittendrin ab.
  const voice = speechSynthesis.getVoices().filter((v) => v.lang.startsWith('de')).sort((a, b) => /premium|enhanced|natural|erweitert/i.test(b.name) - /premium|enhanced|natural|erweitert/i.test(a.name))[0];
  const parts = r.say.match(/[^.!?…]+[.!?…]*\s*/g) || [r.say];
  parts.forEach((p, i) => { const u = new SpeechSynthesisUtterance(p); u.lang = 'de-DE'; if (voice) u.voice = voice; if (i === parts.length - 1) u.onend = () => mine === run && quiet(); u.onerror = () => mine === run && quiet(); speechSynthesis.speak(u); });
}

// ---------- Gespräch ----------
const LINES = ['Deep Thought denkt nach …', 'Rechnet …', 'Wägt ab …', 'Fast so weit …']; let line = 0;
setInterval(() => { const w = document.querySelector('.wait'); if (w) w.textContent = LINES[++line % LINES.length]; }, 2200);
const QUICK = [['Zusammenfassen', 'Fasse diese Seite kurz zusammen.'], ['Übersetzen', 'Übersetze den Inhalt dieser Seite ins Deutsche. Nur die Übersetzung, ohne Menüs und Fußzeilen.'], ['Einfach erklären', 'Erkläre den Inhalt dieser Seite in einfachen Worten.']];
const QUICK_SEL = [['Erklären', 'Erkläre mir diese Stelle.'], ['Übersetzen', 'Übersetze diese Stelle ins Deutsche.'], ['Prüfen', 'Stimmt das? Sag, was daran belegt, zweifelhaft oder falsch ist.']];
const rows = [];
function drawTools() {
  const c = S.config;
  $('tools').replaceChildren(...[spoken ? ib('stop', 'Vorlesen beenden', quiet, true) : null, c.ready && !setup ? ib(c.readAloud ? 'voice' : 'mute', c.readAloud ? 'Antworten werden vorgelesen' : 'Antworten vorlesen', () => { if (c.readAloud) quiet(); ai('read-aloud', !c.readAloud); }, c.readAloud) : null,
    S.turns.length && !setup ? ib('fresh', 'Neues Gespräch', () => { quiet(); ai('clear'); $('q').focus(); }) : null, ib('gear', 'KI und Stimme einrichten', () => { setup = !setup; draw(); }, setup), ib('close', 'Schließen', () => ai('toggle'))].filter(Boolean));
}
function draw() {
  const c = S.config; if (!c.ready) setup = true;
  document.body.className = [S.busy ? 'busy' : '', setup ? 'setup' : S.turns.length || S.error ? '' : 'empty'].join(' ');
  $('source').textContent = c.ready ? `${c.name} · ${c.model}` : 'Noch nicht eingerichtet';
  drawTools();
  if (setup) return drawSetup();
  if ($('talk').firstChild?.className === 'form') { $('talk').replaceChildren(); rows.length = 0; }
  const box = $('talk'), low = box.scrollHeight - box.scrollTop - box.clientHeight < 60;
  // Nur ändern, was neu ist: sonst verschwindet markierter Text, während die Antwort wächst.
  if (rows.length > S.turns.length || !rows.length) { box.replaceChildren(); rows.length = 0; }
  S.turns.forEach((t, i) => {
    const last = i === S.turns.length - 1, key = [t.text, t.note, last && S.busy].join('\n'), old = rows[i];
    if (old?.key === key) return;
    const el = t.me ? h('div.me', {}, h('p', {}, t.text), t.note ? h('small', {}, t.note) : null)
      : h('div', {}, h('div.it', {}, t.text ? rich(t.text) : h('div.wait', {}, LINES[line % LINES.length])), last && S.busy ? null : h('div.acts', {}, ib('copy', 'Kopieren', () => ai('copy', t.text)), ib('voice', 'Vorlesen', () => speak(t.text))));
    if (old) old.el.replaceWith(el); else box.append(el);
    rows[i] = { key, el };
  });
  box.querySelectorAll('.oops, .hello, .reading').forEach((x) => x.remove());
  if (S.busy && S.turns.at(-1)?.me) box.append(h('div.wait.reading', {}, 'Liest die Seite …'));
  if (S.error) box.append(h('div.oops', { role: 'alert' }, S.error.text, S.error.setup ? h('button', { onclick: () => { setup = true; draw(); } }, 'KI einrichten') : null));
  if (!S.turns.length && !S.error) box.append(h('div.hello', {}, S.page ? 'Frag mich etwas zu dieser Seite. Oder zu allem anderen.' : 'Frag ruhig. Die Antwort dauert keine siebeneinhalb Millionen Jahre.'));
  if (low || S.turns.at(-1)?.me) box.scrollTop = box.scrollHeight;
  const quick = S.selection ? QUICK_SEL : S.page && !S.busy ? QUICK : [];
  $('chips').hidden = !quick.length; $('chips').replaceChildren(...(S.busy ? [] : quick.map(([l, text]) => h('button', { onclick: () => { quiet(); ai('ask', { text, needPage: true }); } }, l))));
  $('context').replaceChildren(...(S.selection ? [h('button', { title: 'Auswahl entfernen', onclick: () => ai('drop-selection') }, icon('quote'), h('span.cut', {}, S.selection), icon('close'))]
    : S.page ? [h('button' + (S.withPage ? '' : '.off'), { title: S.withPage ? 'Diese Seite geht mit der Frage an die KI. Klicken, um sie wegzulassen.' : 'Die Seite wird nicht mitgeschickt. Klicken, um sie mitzuschicken.', onclick: () => ai('with-page', !S.withPage) }, fav(S.page.icon), h('span.cut', {}, S.page.title), icon(S.withPage ? 'close' : 'plus'))] : []));
  drawGo();
}
function drawGo() { const can = S?.busy || $('q').value.trim(); $('go').classList.toggle('can', !!can); const k = S?.busy ? 'stop' : 'send'; if ($('go').dataset.k !== k) { $('go').dataset.k = k; $('go').title = S?.busy ? 'Anhalten' : 'Fragen'; $('go').replaceChildren(icon(k)); } }
function grow() { const q = $('q'); q.style.height = 'auto'; q.style.height = Math.min(140, q.scrollHeight) + 'px'; drawGo(); }
function go() { if (S.busy) return ai('stop'); const text = $('q').value.trim(); if (!text) return; quiet(); $('q').value = ''; grow(); ai('ask', { text }); }
$('q').addEventListener('input', grow);
$('q').addEventListener('keydown', (e) => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); if (!S.busy) go(); } });
$('go').onclick = (e) => { e.preventDefault(); go(); };
addEventListener('keydown', (e) => { if (e.key === 'Escape') { if (spoken) quiet(); else if (S?.busy) ai('stop'); else if (setup && S.config.ready) { setup = false; draw(); } else ai('toggle'); } });

// ---------- Einrichten ----------
let form = null;
function drawSetup() {
  const c = S.config; if ($('talk').firstChild?.className === 'form' && form) return form(c);
  rows.length = 0;
  let pick = c.provider || 'claude', voice = c.voice;
  const key = h('input.field', { type: 'password', autocomplete: 'off', spellcheck: false }), url = h('input.field', { placeholder: 'http://192.168.1.20:11434/v1', spellcheck: false, value: c.url }), get = h('button.link', { onclick: () => ai('open', P().keyUrl) });
  const err = h('div.err', { role: 'alert' }), btn = h('button.btn.main', { onclick: () => connect() }), who = h('div.pick'), models = h('select.field', { 'aria-label': 'Modell', onchange: () => ai('model', models.value) }), modelBox = h('div', {}, h('div.cap', {}, 'Modell'), models);
  const vPick = h('div.pick.three'), vKey = h('input.field', { type: 'password', autocomplete: 'off', placeholder: 'Schlüssel von ElevenLabs' }), vSave = h('button.btn', { onclick: async () => { const r = await ai('voice', { id: voice, key: vKey.value }); vErr.textContent = r.error || ''; vKey.value = ''; } }, 'Stimme sichern'), vErr = h('div.err');
  const forget = h('button.btn.danger', { onclick: async () => { await ai('forget', pick); err.textContent = ''; } }, 'Schlüssel löschen'), done = h('button.btn', { onclick: () => { setup = false; draw(); $('q').focus(); } }, 'Fertig');
  const P = () => S.config.providers.find((p) => p.id === pick);
  let shown = '';
  const load = async () => {
    const want = S.config.ready && pick === S.config.provider ? pick + S.config.url : ''; modelBox.hidden = !want; if (want === shown) { if (want) models.value = S.config.model; return; }
    shown = want; if (!want) return;
    models.replaceChildren(h('option', { value: S.config.model }, S.config.model));
    const r = await ai('models'); if (shown !== want || !r.models) return;
    models.replaceChildren(...[...new Set([S.config.model, ...r.models])].map((m) => h('option', { value: m, selected: m === S.config.model }, m)));
  };
  const connect = async () => {
    btn.disabled = true; btn.textContent = 'Prüfe …'; err.textContent = ''; shown = '';
    const r = await ai('connect', { provider: pick, key: key.value, url: url.value });
    btn.disabled = false; key.value = ''; if (r.error) { err.textContent = r.error; form(S.config); } else { setup = false; draw(); $('q').focus(); }
  };
  for (const f of [key, url]) f.addEventListener('keydown', (e) => { if (e.key === 'Enter') connect(); });
  form = (now) => {
    const p = P(), own = pick === 'eigene', active = now.ready && now.provider === pick;
    who.replaceChildren(...now.providers.map((x) => h('button' + (x.id === pick ? '.on' : ''), { onclick: () => { pick = x.id; err.textContent = ''; form(S.config); (pick === 'eigene' ? url : key).focus(); } }, x.name)));
    url.hidden = !own; key.placeholder = p.key ? 'Schlüssel ist gespeichert' : own ? 'Schlüssel (falls nötig)' : `Schlüssel von ${p.name}`; get.hidden = own || p.key; get.textContent = `Schlüssel bei ${p.name} holen`;
    if (!btn.disabled) btn.textContent = active ? 'Neu verbinden' : 'Verbinden';
    vPick.replaceChildren(...now.voices.map((v) => h('button' + (v.id === voice ? '.on' : ''), { onclick: () => { voice = v.id; vErr.textContent = ''; if (v.key) ai('voice', { id: v.id }); form(S.config); } }, v.name)));
    const vk = now.voices.find((v) => v.id === voice)?.key; vKey.hidden = vSave.hidden = !!vk; vKey.placeholder = `Schlüssel von ${voice === 'openai' ? 'OpenAI' : 'ElevenLabs'}`;
    forget.hidden = !p.key; done.hidden = !now.ready; load();
  };
  $('talk').replaceChildren(h('div.form', {}, h('h2', {}, 'Welche KI soll antworten?'), h('p', {}, 'Du brauchst einen eigenen Schlüssel. Der Anbieter rechnet nach Verbrauch ab.'), who, url, key, get, err, btn, modelBox,
    h('div.cap', {}, 'Stimme zum Vorlesen'), vPick, vKey, vSave, vErr, h('div.row', {}, done, forget), h('p.safe', {}, 'Der Schlüssel liegt verschlüsselt auf diesem Computer. Eine Seite geht erst an die KI, wenn du fragst.')));
  form(c); $('talk').scrollTop = 0;
}
window.ui.on('think', (s) => { S = s; draw(); });
window.ui.on('focus', () => { if (S && !setup) $('q').focus(); });
window.ui.on('quiet', quiet);
window.ui.on('restore', (text) => { if (!$('q').value) { $('q').value = text; grow(); } });
window.ui.on('answered', (text) => { if (S?.config.readAloud && document.visibilityState === 'visible') { spoken = false; speak(text); } });

// ---------- Der orangene Nebel. Beim Nachdenken schneller und heller. ----------
{
  const cv = $('mist'), g = cv.getContext('2d'), calm = matchMedia('(prefers-reduced-motion: reduce)');
  const blobs = Array.from({ length: 7 }, () => Array.from({ length: 5 }, Math.random)), COL = ['255,122,26', '255,179,71', '184,50,26'];
  let t = 0, last = 0, force = 0;
  const cloud = (x, y, r, ...stops) => { const f = g.createRadialGradient(x, y, 0, x, y, r); stops.forEach(([p, c]) => f.addColorStop(p, c)); g.fillStyle = f; g.beginPath(); g.arc(x, y, r, 0, 7); g.fill(); };
  const paint = (now) => {
    requestAnimationFrame(paint);
    if (now - last < 33 || document.hidden || (calm.matches && last)) return;
    const busy = S?.busy ? 1 : 0; force += (busy - force) * 0.05; t += Math.min(80, now - last) / 1000 * (0.45 + force * 1.1); last = now;
    const w = cv.clientWidth, hh = cv.clientHeight; if (!w) return;
    if (cv.width !== w) { cv.width = w; cv.height = hh; }
    g.clearRect(0, 0, w, hh);
    const quietly = S?.turns.length ? 0.45 + force * 0.35 : 1, cx = w / 2, cy = hh / 2, base = Math.min(w, hh) * 0.27, glow = (0.9 + 0.1 * Math.sin(t * (2 + force * 3))) * quietly;
    cloud(cx, cy, base * 2, [0, `rgba(184,50,26,${0.28 * glow})`], [1, 'rgba(184,50,26,0)']);
    blobs.forEach((b, i) => { const ph = t * (1 + Math.floor(b[0] * 2)) + b[1] * 6.28, d = base * (0.18 + b[2] * 0.42), r = base * (0.55 + b[3] * 0.55) * (1 + force * 0.12) * (0.92 + 0.08 * Math.sin(ph * 1.7)); cloud(cx + Math.cos(ph) * d * 1.25, cy + Math.sin(ph * 0.8 + i) * d * 0.75, r, [0, `rgba(${COL[i % 3]},${(0.3 + b[4] * 0.25) * glow})`], [1, `rgba(${COL[i % 3]},0)`]); });
    if (!S?.turns.length) cloud(cx, cy, base * 0.55, [0, `rgba(255,231,194,${0.55 * glow})`], [0.5, 'rgba(255,122,26,.18)'], [1, 'rgba(255,122,26,0)']);
  };
  requestAnimationFrame(paint);
}
