'use strict';
const $ = (id) => document.getElementById(id);
const cmd = window.ui.cmd;
let S = null, editing = false, items = [], mark = -1, typed = '', drag = null, lastKey = '';

const put = (id, name) => $(id).append(icon(name));
put('plus', 'plus'); put('back', 'back'); put('forward', 'forward'); put('menu', 'more');
$('private').append(icon('mask'), 'Inkognito');
$('address').placeholder = 'Suchen oder Adresse eingeben';

// ---------- Tabs ----------
const nodes = new Map();
function tabNode(t) {
  const el = h('div.tab', { role: 'tab', data: { id: t.id } }, h('span.ico'), h('span.name'),
    h('button.snd', { title: 'Ton', onclick: (e) => { e.stopPropagation(); cmd('mute', t.id); } }), h('button.x', { title: 'Tab schließen', 'aria-label': 'Tab schließen', onclick: (e) => { e.stopPropagation(); cmd('close', t.id); } }, icon('close')));
  el.addEventListener('pointerdown', (e) => {
    if (e.button !== 0 || e.target.closest('button')) return;
    cmd('select', t.id);
    drag = { id: t.id, el, x: e.clientX, moved: false };
    el.setPointerCapture(e.pointerId);
  });
  el.addEventListener('pointermove', (e) => {
    if (!drag || drag.el !== el) return;
    let dx = e.clientX - drag.x;
    if (!drag.moved && Math.abs(dx) < 5) return;
    drag.moved = true; el.classList.add('dragging');
    const all = [...$('tabs').children], i = all.indexOf(el), other = all[i + Math.sign(dx)];
    if (other && other.classList.contains('pinned') === el.classList.contains('pinned') && Math.abs(dx) > other.offsetWidth / 2) {
      const w = other.offsetWidth + 2;
      if (dx > 0) other.after(el); else other.before(el);
      drag.x += Math.sign(dx) * w; dx -= Math.sign(dx) * w;
    }
    el.style.transform = `translateX(${dx}px)`;
  });
  const end = () => {
    if (!drag || drag.el !== el) return;
    const { moved } = drag; drag = null;
    el.classList.remove('dragging'); el.style.transform = '';
    if (moved) cmd('move', t.id, [...$('tabs').children].indexOf(el));
  };
  el.addEventListener('pointerup', end); el.addEventListener('pointercancel', end);
  el.addEventListener('auxclick', (e) => { if (e.button === 1) { e.preventDefault(); cmd('close', t.id); } });
  el.addEventListener('contextmenu', () => cmd('tab-menu', t.id));
  return el;
}
function drawTabs() {
  const seen = new Set();
  S.tabs.forEach((t, i) => {
    seen.add(t.id);
    let el = nodes.get(t.id);
    if (!el) nodes.set(t.id, (el = tabNode(t)));
    el.classList.toggle('on', t.id === S.activeId); el.classList.toggle('beside', t.mate != null && t.mate === S.activeId); el.classList.toggle('paired', t.mate != null); el.classList.toggle('pinned', t.pinned);
    el.setAttribute('aria-selected', t.id === S.activeId); el.title = t.title;
    const key = t.loading ? 'spin' : t.start ? 'start' : t.icon || 'globe';
    if (el.dataset.key !== key) { el.dataset.key = key; el.firstChild.replaceChildren(t.loading ? h('div.spin') : t.start ? icon('home') : fav(t.icon)); }
    if (el.children[1].textContent !== t.title) el.children[1].textContent = t.title;
    const snd = el.children[2], sk = t.muted ? 'mute' : t.audible ? 'sound' : '';
    if (snd.dataset.k !== sk) { snd.dataset.k = sk; snd.hidden = !sk; snd.replaceChildren(...(sk ? [icon(sk)] : [])); }
    if (!drag && $('tabs').children[i] !== el) $('tabs').insertBefore(el, $('tabs').children[i] || null);
  });
  for (const [id, el] of nodes) if (!seen.has(id)) { el.remove(); nodes.delete(id); }
  measure();
}
function measure() {
  const loose = S.tabs.filter((t) => !t.pinned).length;
  document.body.classList.toggle('narrow', loose > 0 && ($('strip').clientWidth - 160) / loose < 92);
}

// ---------- Leiste ----------
function drawBar() {
  const a = S.active; if (!a) return;
  $('back').disabled = !a.back; $('forward').disabled = !a.forward;
  const rk = a.loading ? 'close' : 'reload';
  if ($('reload').dataset.k !== rk) { $('reload').dataset.k = rk; $('reload').replaceChildren(icon(rk)); $('reload').title = a.loading ? 'Stopp' : 'Neu laden'; }
  const site = $('site'), sk = a.web ? (a.secure ? 'shield' : 'warn') : a.internal && !a.start ? 'home' : 'search';
  const key = sk + a.blocked + a.shield;
  if (site.dataset.k !== key) {
    site.dataset.k = key;
    site.className = a.web && !a.secure ? 'warn' : '';
    site.title = !a.web ? '' : a.secure ? `Sichere Verbindung${a.shield ? ` · ${a.blocked} blockiert` : ' · Schutz aus'}` : 'Nicht verschlüsselt';
    site.replaceChildren(icon(sk), ...(a.web && a.shield && a.blocked ? [String(a.blocked)] : []));
    site.style.opacity = a.web && a.shield === false ? 0.5 : 1;
  }
  $('read').hidden = !a.readable && !a.reading; $('read').classList.toggle('on', a.reading);
  if (!$('read').firstChild) $('read').append(icon('read'));
  $('star').hidden = !a.web; $('star').classList.toggle('on', !!a.bookmarked);
  if (!$('star').firstChild) $('star').append(icon('star'));
  $('zoom').hidden = a.zoom === 100; $('zoom').textContent = a.zoom + ' %';
  $('line').classList.toggle('on', a.loading);
  if (!editing) {
    $('address').value = a.pretty;
    $('pill').classList.toggle('empty', !a.pretty);
    const m = a.web ? /^(https?:\/\/)?([^/?#]*)(.*)$/s.exec(a.pretty) : null;
    $('shown').replaceChildren(...(m ? [m[1] || '', h('b', {}, m[2]), m[3]] : [h('b', {}, a.pretty)]));
  }
  $('crash').hidden = !a.crashed;
}
function drawMarks() {
  $('marks').hidden = !S.bar;
  const key = JSON.stringify(S.bookmarks);
  if (key === lastKey) return;
  lastKey = key;
  const open = (b, e) => (b.folder ? cmd('bookmark-folder', b.folder) : cmd('bookmark-open', b.url, e.metaKey || e.ctrlKey || e.button === 1));
  $('marks').replaceChildren(...S.bookmarks.map((b) => h('button', { title: b.url || b.title, onclick: (e) => open(b, e), onauxclick: (e) => e.button === 1 && open(b, e), oncontextmenu: () => b.id && cmd('bookmark-menu', b.id) }, b.folder ? icon('folder') : fav(b.icon), h('span.cut', {}, b.title))));
  fitMarks();
}
function fitMarks() {
  const box = $('marks'); box.querySelector('.over')?.remove();
  const all = [...box.children]; all.forEach((c) => (c.hidden = false));
  const max = box.clientWidth - 46;
  const cut = all.findIndex((c) => c.offsetLeft + c.offsetWidth > max);
  if (cut < 0) return;
  all.slice(cut).forEach((c) => (c.hidden = true));
  box.append(h('button.over', { title: 'Weitere Lesezeichen', onclick: () => cmd('bookmark-overflow', cut) }, icon('more')));
}
function drawDownloads() {
  const d = S.downloads, el = $('downloads');
  el.hidden = !d.any;
  const key = `${d.running}|${Math.round(d.progress * 100)}`;
  if (el.dataset.k === key) return;
  el.dataset.k = key; el.classList.toggle('busy', d.running > 0);
  const kids = [icon('down')];
  if (d.running) {
    const t = document.createElement('template'), len = 2 * Math.PI * 13, p = d.progress < 0 ? 0.25 : d.progress;
    t.innerHTML = `<svg class="ring" viewBox="0 0 30 30"><circle cx="15" cy="15" r="13"/><circle cx="15" cy="15" r="13" stroke-dasharray="${len}" stroke-dashoffset="${len * (1 - p)}"/></svg>`;
    kids.push(t.content.firstChild);
  }
  el.replaceChildren(...kids);
}
window.ui.on('state', (s) => {
  const switched = S && S.activeId !== s.activeId;
  S = s;
  document.body.className = `${s.mac ? 'mac' : 'win'}${s.fullscreen ? ' full' : ''}${s.isPrivate ? ' secret' : ''}`;
  $('think').classList.toggle('on', s.thinking); $('private').hidden = !s.isPrivate;
  $('menu').classList.toggle('news', !!s.update);
  $('space').hidden = !s.space; if (s.space && $('space').dataset.k !== s.space.id) { $('space').dataset.k = s.space.id; $('space').replaceChildren(h('i'), s.space.name); }
  $('split').hidden = !s.split; if (s.split) { const [l, r] = s.split; Object.assign($('split').style, { left: `${l.x + l.width}px`, width: `${r.x - l.x - l.width}px`, top: `${l.y}px`, height: `${l.height}px` }); }
  if (switched && editing && document.activeElement !== $('address')) stopEdit();
  drawTabs(); drawBar(); drawMarks(); drawDownloads();
});
addEventListener('resize', () => { if (S) { measure(); fitMarks(); } });

for (const b of ['back', 'forward']) {
  let timer;
  $(b).onclick = () => { if (!$(b).dataset.held) cmd(b); delete $(b).dataset.held; };
  $(b).oncontextmenu = () => cmd('history-menu', b);
  $(b).onpointerdown = (e) => { if (e.button === 0) timer = setTimeout(() => { $(b).dataset.held = 1; cmd('history-menu', b); }, 450); };
  $(b).onpointerup = $(b).onpointerleave = () => clearTimeout(timer);
}
$('plus').onclick = () => cmd('new-tab');
$('reload').onclick = (e) => cmd('reload', e.shiftKey);
$('menu').onclick = () => cmd('menu');
$('site').onclick = () => (S.active?.web ? cmd('site-info') : focusAddress());
$('star').onclick = () => cmd('bookmark');
$('space').onclick = () => cmd('space-menu');
// Windows nimmt der Leiste den Mauszeiger weg, sobald eine Seite den Fokus bekommt. Deshalb zählt die gedrückte Taste, nicht das Festhalten.
let dragging = false;
$('split').onpointerdown = (e) => { dragging = true; $('split').setPointerCapture(e.pointerId); };
addEventListener('pointermove', (e) => { if (!dragging || !S.split) return; if (!(e.buttons & 1)) { dragging = false; return; } const [l, r] = S.split; cmd('ratio', (e.clientX - l.x - 4) / (r.x + r.width - l.x - 8)); });
addEventListener('pointerup', () => { dragging = false; });
$('split').ondblclick = () => cmd('ratio', 0.5);
$('read').onclick = () => cmd('read');
$('zoom').onclick = () => cmd('zoom-reset');
$('think').onclick = () => cmd('ai', 'toggle');
$('downloads').onclick = () => cmd('downloads');
$('revive').onclick = () => cmd('reload');
$('drag').ondblclick = () => cmd('maximize');
$('tabs').addEventListener('wheel', (e) => { if (Math.abs(e.deltaY) > 20 && e.shiftKey) $('tabs').scrollLeft += e.deltaY; }, { passive: true });

// ---------- Adresszeile ----------
const input = $('address');
function focusAddress() { input.focus(); startEdit(); }
function startEdit() {
  if (editing) { input.select(); return; }
  editing = true; $('pill').classList.add('edit');
  const a = S?.active;
  input.value = !a || a.start ? '' : a.web ? a.url : a.pretty;
  typed = input.value; input.select();
}
function stopEdit() {
  editing = false; items = []; mark = -1; $('pill').classList.remove('edit');
  cmd('suggest-close'); if (S) drawBar();
}
input.addEventListener('focus', startEdit);
let mouseFocus = false;
input.addEventListener('mousedown', () => { mouseFocus = document.activeElement !== input; });
input.addEventListener('mouseup', (e) => { if (mouseFocus && input.selectionStart === input.selectionEnd) { e.preventDefault(); input.select(); } mouseFocus = false; });
input.addEventListener('blur', () => { if (document.hasFocus()) stopEdit(); });
const box = () => { const r = $('pill').getBoundingClientRect(); return { x: r.x, y: r.y, width: r.width, height: r.height }; };
input.addEventListener('input', async (e) => {
  const q = input.value; typed = q; mark = 0;
  if (!q.trim()) { items = []; cmd('suggest-close'); return; }
  const grow = e.inputType?.startsWith('insert') && input.selectionEnd === q.length && !e.isComposing;
  const r = await cmd('suggest', q, { box: box(), grow });
  if (input.value !== q || !editing) return;
  items = r.items;
  if (grow && r.complete) { input.value = q + r.complete.slice(q.length); input.setSelectionRange(q.length, input.value.length); }
});
window.ui.on('suggest-items', (d) => { if (d.query === typed) items = d.items; });
input.addEventListener('keydown', (e) => {
  if (e.isComposing) return;
  if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && items.length) {
    e.preventDefault();
    mark = (mark + (e.key === 'ArrowDown' ? 1 : -1) + items.length) % items.length;
    const it = items[mark];
    input.value = mark === 0 ? typed : it.kind === 'search' ? it.text : it.url;
    cmd('suggest-mark', mark);
  } else if (e.key === 'Enter') {
    e.preventDefault();
    const newTab = e.altKey || e.metaKey;
    if (mark > 0 && items[mark]) cmd('pick', mark, newTab); else cmd('go', input.value, { newTab });
    input.blur(); stopEdit();
  } else if (e.key === 'Escape') {
    e.preventDefault();
    if (items.length) { items = []; cmd('suggest-close'); input.value = typed; } else { input.blur(); stopEdit(); cmd('focus-page'); }
  }
});
window.ui.on('focus-address', () => { editing = false; focusAddress(); });
window.ui.on('content-focused', () => { if (editing) { input.blur(); stopEdit(); } });
