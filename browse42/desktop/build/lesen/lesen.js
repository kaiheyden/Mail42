// Lesemodus für Mac, Windows und Android: zeigt den Artikel ohne Drumherum und liest ihn vor.
// Baut nur DOM-Knoten und nie HTML aus Text, damit es auch auf streng abgesicherten Seiten geht.
import { Readability } from '@mozilla/readability';

const KEY = '__b42lesen';
const ICONS = {
  play: 'M6 4.2 15 10l-9 5.800z', pause: 'M7 4.500v11M13 4.500v11', prev: 'M14 5 8 10l6 5zM5.500 5v10', next: 'M6 5l6 5-6 5zM14.500 5v10', close: 'm5.500 5.500 9 9m0-9-9 9',
  theme: 'M10 3.500a6.500 6.500 0 1 0 0 13zM10 3.500a6.500 6.500 0 0 1 0 13',
};
const h = (tag, props = {}, ...kids) => {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) if (k.startsWith('on')) el.addEventListener(k.slice(2), v); else el.setAttribute(k, v);
  el.append(...kids.filter((x) => x != null)); return el;
};
const icon = (name) => {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg'), p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  s.setAttribute('viewBox', '0 0 20 20'); s.setAttribute('aria-hidden', 'true'); p.setAttribute('d', ICONS[name]); s.append(p); return s;
};
const CSS = `
:host { all: initial; display: block !important; min-height: 100vh; background: var(--bg); color: var(--fg); font: 400 var(--size)/1.65 var(--face); -webkit-font-smoothing: antialiased; overflow-wrap: break-word; user-select: text;
  --sans: Inter, -apple-system, "Segoe UI", Roboto, sans-serif; --face: var(--sans); --bg: #FAFAF9; --fg: #1C1C1A; --muted: #6E6E69; --line: #E2E2DD; --soft: #F1F1EE; --mark: rgba(232,111,0,.13); --link: #0068D9; color-scheme: light; }
:host([serif]) { --face: "Iowan Old Style", Charter, Georgia, "Noto Serif", serif; }
:host([look=sepia]) { --bg: #F6EEDF; --fg: #40352A; --muted: #7D6E5C; --line: #E3D6C0; --soft: #EFE4D0; --link: #8A4B00; }
:host([look=dunkel]) { --bg: #000; --fg: #DEDEDA; --muted: #A3A39E; --line: #262624; --soft: #141413; --mark: rgba(255,154,60,.17); --link: #6CB2FF; color-scheme: dark; }
* { box-sizing: border-box; }
main { max-width: 700px; margin: 0 auto; padding: 56px 24px 150px; }
header { border-bottom: 1px solid var(--line); padding-bottom: 22px; margin-bottom: 26px; }
header p { font: 500 14px/1.5 var(--sans); color: var(--muted); margin: 0; }
header h1 { font-size: 1.85em; line-height: 1.2; letter-spacing: -.02em; margin: 10px 0 12px; font-weight: 700; text-wrap: balance; }
h1, h2, h3, h4 { line-height: 1.3; letter-spacing: -.01em; margin: 1.7em 0 .5em; } h2 { font-size: 1.35em; } h3 { font-size: 1.15em; } h4 { font-size: 1em; }
p, ul, ol, blockquote, pre, table, figure { margin: 0 0 1.1em; } ul, ol { padding-left: 1.4em; } li { margin: .3em 0; } li > p { margin: 0; }
a { color: var(--link); text-decoration-thickness: 1px; text-underline-offset: 2px; }
img, video, svg, canvas { max-width: 100% !important; height: auto !important; } img { border-radius: 10px; } figure { margin-left: 0; margin-right: 0; }
figcaption, small { font-size: .8em; color: var(--muted); line-height: 1.45; } iframe { max-width: 100%; border: 0; width: 100%; aspect-ratio: 16/9; border-radius: 10px; }
blockquote { margin-left: 0; padding-left: 18px; border-left: 3px solid var(--line); color: var(--muted); }
pre, code { font-family: ui-monospace, Menlo, Consolas, monospace; font-size: .86em; } pre { background: var(--soft); padding: 14px 16px; border-radius: 12px; overflow-x: auto; } 
table { border-collapse: collapse; display: block; overflow-x: auto; font-size: .88em; } td, th { border: 1px solid var(--line); padding: 7px 10px; text-align: left; } hr { border: 0; border-top: 1px solid var(--line); margin: 2em 0; }
[now] { background: var(--mark); box-shadow: 0 0 0 7px var(--mark); border-radius: 3px; } :host([talk]) [say] { cursor: pointer; }
nav { position: fixed; left: 50%; bottom: 22px; transform: translateX(-50%); display: flex; align-items: center; gap: 2px; padding: 6px; border-radius: 28px; background: #0D0D0D; color: #F2F2EF; box-shadow: 0 10px 34px rgba(0,0,0,.35), 0 0 0 .5px rgba(255,255,255,.16); user-select: none; max-width: calc(100vw - 16px); }
button { all: unset; box-sizing: border-box; font: 500 14px/1 var(--sans); min-width: 44px; height: 44px; border-radius: 22px; display: inline-flex; align-items: center; justify-content: center; gap: 7px; cursor: pointer; color: #F2F2EF; white-space: nowrap; }
button:hover { background: #262624; } button:focus-visible { outline: 2px solid #0A84FF; } button.main { background: #FF7A1A; color: #000; padding: 0 17px 0 13px; font-weight: 600; } button.main:hover { background: #FFB347; }
button, button svg { flex: none; } button svg { width: 20px; height: 20px; fill: none; stroke: currentColor; stroke-width: 1.8; stroke-linejoin: round; stroke-linecap: round; } button.main svg { fill: currentColor; }
button.serif { font-family: Georgia, "Noto Serif", serif; font-size: 18px; } button small { font: 500 12px/1 var(--sans); color: inherit; } button big { font: 500 18px/1 var(--sans); }
.note { position: fixed; left: 50%; bottom: 88px; transform: translateX(-50%); background: #0D0D0D; color: #F2F2EF; padding: 10px 16px; border-radius: 16px; font: 500 14px/1.4 var(--sans); margin: 0; }
i { width: 1px; height: 22px; background: #333; margin: 0 3px; } [hidden] { display: none !important; }
@media (max-width: 520px) { main { padding: 30px 20px 140px; } button { min-width: 42px; } }
@media print { nav { display: none; } :host { background: none; color: #000; } }
`;
const LOOKS = ['hell', 'sepia', 'dunkel'];

/** Öffnet oder schließt den Lesemodus. host: { save, closed, speak?, quiet? }. Gibt zurück, ob er jetzt offen ist, oder null, wenn die Seite keinen Artikel hat. */
export function toggle(set, host) {
  if (globalThis[KEY]) { globalThis[KEY].close(); return false; }
  const a = new Readability(document.cloneNode(true), { serializer: (el) => el, charThreshold: 250 }).parse();
  if (!a || !a.content || (a.length || 0) < 200) return null;
  for (const el of a.content.querySelectorAll('*')) for (const { name } of [...el.attributes]) if (/^on|^(style|class|align|bgcolor|width|height|hidden|now|say)$/i.test(name) && !(name === 'width' && el.tagName === 'IFRAME')) el.removeAttribute(name);
  a.content.querySelectorAll('form, button, input, select, textarea, script, style, link, object, embed').forEach((el) => el.remove());

  const lang = (a.lang || document.documentElement.lang || navigator.language || 'de').trim();
  const box = document.createElement('browse42-lesen'), root = box.attachShadow({ mode: 'closed' });
  const sheet = new CSSStyleSheet(); sheet.replaceSync(CSS); root.adoptedStyleSheets = [sheet];
  const words = (a.textContent || '').trim().split(/\s+/).length;
  // Hat die Seite genau eine Überschrift, zählt die und nicht der Name des Fensters. Im Artikel steht sie dann nicht noch einmal.
  const flat = (x) => (x?.textContent || '').replace(/\s+/g, ' ').trim(), tops = [...document.querySelectorAll('h1')].map(flat).filter(Boolean);
  const first = a.content.querySelector('h1, h2'), heading = tops.length === 1 && tops[0].length < 300 && tops[0];
  if (first && (flat(first) === heading || flat(first) === (a.title || '').trim())) first.remove();
  const title = h('h1', {}, heading || a.title || document.title);
  const main = h('main', { lang, dir: a.dir || 'auto' }, h('header', {}, h('p', {}, a.siteName || location.hostname.replace(/^www\./, '')), title,
    h('p', {}, [a.byline && a.byline.trim().slice(0, 120), `${Math.max(1, Math.round(words / 220))} Min. Lesezeit`].filter(Boolean).join(' · '))), a.content);

  // ---------- Vorlesen ----------
  const blocks = [title]; // jeder Absatz mit eigenem Text, ohne Doppeltes
  for (const el of a.content.querySelectorAll('p, li, h1, h2, h3, h4, h5, h6, blockquote, dd, dt, div, section')) {
    const own = [...el.childNodes].some((n) => (n.nodeType === 3 && n.data.trim()) || (n.nodeType === 1 && /^(A|B|I|EM|STRONG|SPAN|CODE|MARK|Q|TIME|ABBR|CITE|SUB|SUP|U|S)$/.test(n.tagName) && n.textContent.trim()));
    if (own && !el.closest('figure, table, pre') && !blocks.some((b) => b !== title && b.contains(el))) blocks.push(el);
  }
  blocks.forEach((el, i) => { el.setAttribute('say', ''); el.addEventListener('click', (e) => { if (state !== 'off' && !e.target.closest('a')) start(i); }); });
  /** Kurze Stücke an Satzenden: Pause und Tempo greifen sofort, und keine Stimme bricht bei langen Texten ab. */
  const pieces = (el) => {
    const c = el.cloneNode(true); c.querySelectorAll('sup').forEach((s) => s.remove());
    const text = c.textContent.replace(/\[\d+\]/g, '').replace(/\s+/g, ' ').trim(); if (!text) return [];
    const out = [];
    for (const { segment } of new Intl.Segmenter(lang.slice(0, 2), { granularity: 'sentence' }).segment(text)) { const l = out.length - 1; if (l >= 0 && (out[l] + segment).length < 180) out[l] += segment; else for (let s = segment; s; s = s.slice(400)) out.push(s.slice(0, 400)); }
    return out;
  };
  let state = 'off', at = 0, part = 0, run = 0, list = [], scrolled = 0;
  const voice = () => {
    const l = lang.slice(0, 2).toLowerCase(), all = speechSynthesis.getVoices().filter((v) => v.lang.toLowerCase().startsWith(l));
    return all.find((v) => /premium|siri|natural/i.test(v.name)) || all.find((v) => /enhanced|erweitert/i.test(v.name)) || all.find((v) => v.default) || all.find((v) => v.lang.toLowerCase() === lang.toLowerCase()) || all[0] || null;
  };
  const utter = (text, id) => {
    if (host.speak) return host.speak(text, lang, set.rate, id);
    const u = new SpeechSynthesisUtterance(text); u.lang = lang; u.rate = set.rate; const v = voice(); if (v) u.voice = v;
    u.onend = () => next(id); u.onerror = (e) => { if (!/interrupted|canceled/.test(e.error)) fail(id); }; speechSynthesis.speak(u);
  };
  const quiet = () => { run++; if (host.quiet) host.quiet(); else speechSynthesis.cancel(); };
  const show = () => {
    main.querySelector('[now]')?.removeAttribute('now');
    if (state !== 'off') {
      const el = blocks[at]; el.setAttribute('now', ''); const r = el.getBoundingClientRect();
      if (Date.now() - scrolled > 4000 && (r.top < 60 || r.bottom > innerHeight - 110)) scrollTo({ top: scrollY + r.top - Math.max(80, (innerHeight - r.height) / 3), behavior: 'smooth' });
    }
    box.toggleAttribute('talk', state !== 'off'); more.forEach((b) => { b.hidden = state === 'off'; }); less.forEach((b) => { b.hidden = state !== 'off' && innerWidth < 620; });
    play.replaceChildren(icon(state === 'on' ? 'pause' : 'play'), state === 'on' ? 'Pause' : state === 'wait' ? 'Weiter' : 'Vorlesen'); rate.textContent = `${String(set.rate).replace('.', ',')}×`;
  };
  const say = () => {
    while (at < blocks.length && !(list = pieces(blocks[at])).length) { at++; part = 0; }
    if (at >= blocks.length) { state = 'off'; at = part = 0; return show(); }
    if (part >= list.length) part = 0;
    show(); utter(list[part], ++run);
  };
  const next = (id) => { if (id !== run || state !== 'on') return; if (++part >= list.length) { at++; part = 0; } say(); };
  const fail = (id) => { if (id !== run) return; state = 'off'; show(); note.textContent = 'Auf diesem Gerät fehlt eine Stimme zum Vorlesen.'; note.hidden = false; };
  const start = (i) => { quiet(); at = Math.max(0, Math.min(i, blocks.length - 1)); part = 0; state = 'on'; note.hidden = true; say(); };
  const toggleTalk = () => {
    if (state === 'on') { state = 'wait'; quiet(); show(); } else if (state === 'wait') { state = 'on'; quiet(); say(); }
    else { const y = blocks.findIndex((b) => b.getBoundingClientRect().bottom > 40); start(scrollY < 200 ? 0 : Math.max(0, y)); }
  };

  // ---------- Bedienung ----------
  const look = () => {
    box.setAttribute('look', set.theme); box.toggleAttribute('serif', !!set.serif); box.style.setProperty('--size', `${set.size}px`);
    page.replaceSync(`body { display: none !important; } html { background: ${{ hell: '#FAFAF9', sepia: '#F6EEDF', dunkel: '#000' }[set.theme]} !important; overflow: auto !important; height: auto !important; position: static !important; padding: 0 !important; margin: 0 !important; transform: none !important; filter: none !important; font-size: 16px !important; }`);
  };
  const change = (v) => { Object.assign(set, v); look(); show(); host.save(v); };
  const btn = (name, label, fn, kid) => h('button', { type: 'button', class: name, title: label, 'aria-label': label, onclick: fn }, kid);
  const play = h('button', { type: 'button', class: 'main', onclick: toggleTalk });
  const rate = btn('', 'Tempo', () => { const all = [1, 1.25, 1.5, 1.75, 2, 0.8]; change({ rate: all[(all.indexOf(set.rate) + 1) % all.length] }); if (state === 'on') { quiet(); say(); } });
  const more = [btn('', 'Absatz zurück', () => start(at - 1), icon('prev')), btn('', 'Absatz vor', () => start(at + 1), icon('next')), rate];
  const less = [btn('', 'Kleinere Schrift', () => change({ size: Math.max(14, set.size - 1) }), h('small', {}, 'A')), btn('', 'Größere Schrift', () => change({ size: Math.min(32, set.size + 1) }), h('big', {}, 'A')),
    btn('serif', 'Schriftart', () => change({ serif: !set.serif }), 'Aa'), btn('', 'Hell, Sepia oder Dunkel', () => change({ theme: LOOKS[(LOOKS.indexOf(set.theme) + 1) % 3] }), icon('theme'))];
  const note = h('p', { class: 'note', role: 'status' }); note.hidden = true;
  const gap = h('i'); less.push(gap);
  root.append(main, note, h('nav', { 'aria-label': 'Lesemodus' }, play, ...more, gap, ...less.slice(0, -1), h('i'), btn('', 'Lesemodus schließen', () => close(), icon('close'))));
  main.addEventListener('click', (e) => {
    const l = e.target.closest('a'), id = l && (l.getAttribute('href') || '').startsWith('#') && l.getAttribute('href').slice(1); if (!id) return;
    e.preventDefault(); const to = [...main.querySelectorAll('[id], [name]')].find((x) => x.id === id || x.getAttribute('name') === id); if (to) to.scrollIntoView({ behavior: 'smooth' });
  });

  const y = scrollY, page = new CSSStyleSheet(), before = document.adoptedStyleSheets;
  const hand = () => { scrolled = Date.now(); };
  const keys = (e) => { if (e.key === 'Escape') { e.preventDefault(); e.stopImmediatePropagation(); close(); } else if (!e.metaKey && !e.ctrlKey && !e.altKey && !/^(Arrow|Page|Home|End|Tab| |Enter|F\d)/.test(e.key)) e.stopImmediatePropagation(); };
  function close(quietly) {
    state = 'off'; quiet(); delete globalThis[KEY]; removeEventListener('keydown', keys, true); removeEventListener('wheel', hand); removeEventListener('touchmove', hand); removeEventListener('pagehide', gone);
    box.remove(); document.adoptedStyleSheets = [...document.adoptedStyleSheets].filter((s) => s !== page); scrollTo(0, y); if (!quietly) host.closed();
  }
  const gone = () => { state = 'off'; quiet(); };
  look(); show();
  document.querySelectorAll('video, audio').forEach((m) => { try { m.pause(); } catch { /* egal */ } });
  document.adoptedStyleSheets = [...before, page]; document.documentElement.append(box); scrollTo(0, 0);
  addEventListener('keydown', keys, true); addEventListener('wheel', hand, { passive: true }); addEventListener('touchmove', hand, { passive: true }); addEventListener('pagehide', gone);
  globalThis[KEY] = { close, next, fail, talk: toggleTalk, pause: () => { if (state === 'on') toggleTalk(); }, change, get text() { return main.innerText; } };
  return true;
}
