'use strict';
// Kleine Helfer für alle Oberflächen. Texte kommen immer als Text ins Dokument, nie als HTML.
const ICONS = {
  back: '<path d="M10 3 5 8l5 5"/>', forward: '<path d="m6 3 5 5-5 5"/>', reload: '<path d="M13 8a5 5 0 1 1-1.5-3.6M13 2.5v2.6h-2.6"/>', close: '<path d="m4.5 4.5 7 7m0-7-7 7"/>',
  plus: '<path d="M8 3.2v9.6M3.2 8h9.6"/>', star: '<path d="m8 2.3 1.75 3.6 3.95.55-2.87 2.77.7 3.93L8 11.28l-3.53 1.87.7-3.93L2.3 6.45l3.95-.55z"/>', more: '<path d="M3.5 8h.01M8 8h.01M12.5 8h.01" stroke-width="2.4"/>',
  down: '<path d="M8 2.8v7.4m-3-2.9 3 3 3-3M3.2 13.2h9.6"/>', shield: '<path d="M8 1.9 13 3.7v3.9c0 3-2 5.3-5 6.5-3-1.2-5-3.500-5-6.500V3.700z"/>', warn: '<path d="M8 2.500 14 13H2zM8 6.600v3M8 11.300h.01"/>',
  search: '<circle cx="7" cy="7" r="4.200"/><path d="m10.200 10.200 3.300 3.300"/>', globe: '<circle cx="8" cy="8" r="5.700"/><path d="M2.300 8h11.400M8 2.300c3.500 3.700 3.500 7.700 0 11.400M8 2.300c-3.500 3.700-3.500 7.700 0 11.400"/>', clock: '<circle cx="8" cy="8" r="5.700"/><path d="M8 4.800V8l2.200 1.500"/>',
  tab: '<rect x="2.500" y="3.500" width="11" height="9" rx="2"/><path d="M2.500 6.500h11"/>', folder: '<path d="M2.300 12V4.600c0-.6.5-1.100 1.100-1.100h2.900l1.500 1.700h4.800c.6 0 1.100.5 1.100 1.100V12c0 .6-.5 1-1.100 1H3.400c-.6 0-1.100-.4-1.100-1z"/>',
  sound: '<path d="M2.800 6.300v3.400h2.300L8.300 12.400V3.600L5.100 6.300zM10.700 5.900a3 3 0 0 1 0 4.200M12.400 4.200a5.400 5.400 0 0 1 0 7.600"/>', mute: '<path d="M2.800 6.300v3.400h2.300L8.300 12.400V3.600L5.100 6.300zM10.800 6.300l3.400 3.400m0-3.400-3.400 3.400"/>',
  mask: '<path d="M1.800 5.400c4-1.500 8.400-1.500 12.400 0 0 3.600-1.200 5.600-3.300 5.600-1.600 0-1.900-1.500-2.900-1.500S6.700 11 5.100 11C3 11 1.800 9 1.800 5.400z"/><path d="M4.500 7.300h1.700M9.800 7.300h1.700"/>', key: '<circle cx="5.300" cy="10.700" r="2.800"/><path d="m7.300 8.700 5.500-5.500M10.500 5.500l1.800 1.800"/>',
  read: '<path d="M8 4.600C6.700 3.500 4.700 3.100 2.300 3.200v8.900c2.400-.1 4.400.3 5.700 1.300 1.300-1 3.300-1.400 5.700-1.300V3.200C11.300 3.100 9.300 3.500 8 4.600zM8 4.600v8.800"/>', up: '<path d="m4 10 4-4 4 4"/>', dn: '<path d="m4 6 4 4 4-4"/>', trash: '<path d="M3 4.500h10M6.200 4.500V3h3.600v1.500M4.300 4.500l.6 8.500h6.200l.6-8.500"/>', edit: '<path d="M10.700 3 13 5.300 5.700 12.600l-2.900.6.6-2.900z"/>', eye: '<path d="M1.800 8S4 3.900 8 3.900 14.200 8 14.200 8 12 12.100 8 12.100 1.800 8 1.800 8z"/><circle cx="8" cy="8" r="1.800"/>',
  copy: '<rect x="5.500" y="5.500" width="7.700" height="7.700" rx="1.800"/><path d="M10.500 3.200v-.1c0-.2-.6-.3-1-.3H4.200c-.8 0-1.400.6-1.400 1.400v5.300c0 .5.100 1 .4 1"/>', pause: '<path d="M5.500 3.500v9M10.500 3.500v9"/>', play: '<path d="M5 3.300 12 8l-7 4.700z"/>', file: '<path d="M4 2.500h5l3 3v8H4zM9 2.500v3h3"/>', gear: '<circle cx="8" cy="8" r="2"/><path d="M8 1.800v1.700M8 12.500v1.700M1.800 8h1.700M12.500 8h1.700M3.600 3.600l1.200 1.200M11.200 11.200l1.200 1.200M3.600 12.400l1.200-1.200M11.200 4.800l1.200-1.200"/>',
  chev: '<path d="m5 3.500 4 4.500-4 4.500"/>', grip: '<path d="M6 4h.01M10 4h.01M6 8h.01M10 8h.01M6 12h.01M10 12h.01" stroke-width="2"/>', update: '<path d="M8 12.800V4.500M4.700 7.500 8 4.200l3.300 3.300"/>', phone: '<rect x="4.500" y="1.800" width="7" height="12.400" rx="1.700"/><path d="M7.300 12h1.400"/>', screen: '<rect x="2.300" y="3" width="11.400" height="8" rx="1.200"/><path d="M6 13.500h4"/>', home: '<path d="M2.800 7.500 8 3l5.200 4.500V13H9.700V9.700H6.300V13H2.800z"/>',
};
function icon(name, cls = '') {
  const t = document.createElement('template');
  t.innerHTML = `<svg class="i ${cls}" viewBox="0 0 16 16" aria-hidden="true">${ICONS[name]}</svg>`;
  return t.content.firstChild;
}
/** h('div.klasse', {title: '…', onclick: fn}, kind, 'text') */
function h(sel, props = {}, ...kids) {
  const [tag, ...cls] = sel.split('.');
  const el = document.createElement(tag || 'div');
  if (cls.length) el.className = cls.join(' ');
  for (const [k, v] of Object.entries(props || {})) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'data') Object.assign(el.dataset, v);
    else if (k in el && k !== 'list') el[k] = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  el.append(...kids.flat().filter((x) => x != null && x !== false));
  return el;
}
const fav = (src, fallback = 'globe') => {
  if (!src) return icon(fallback);
  const img = h('img.fav', { src, alt: '', draggable: false });
  img.onerror = () => img.replaceWith(icon(fallback));
  return img;
};
const size = (n) => (n < 1000 ? `${n} B` : n < 1e6 ? `${Math.round(n / 1000)} KB` : n < 1e9 ? `${(n / 1e6).toLocaleString('de', { maximumFractionDigits: 1 })} MB` : `${(n / 1e9).toLocaleString('de', { maximumFractionDigits: 2 })} GB`);
/** Eine Zeile zum Stand eines Downloads. */
function downloadText(d) {
  if (d.state === 'done') return d.exists ? size(d.received) : 'Verschoben oder gelöscht';
  if (d.state === 'failed') return 'Fehlgeschlagen';
  if (d.state === 'cancelled') return 'Abgebrochen';
  if (d.paused) return `Angehalten · ${size(d.received)}`;
  if (d.interrupted) return 'Unterbrochen';
  const left = d.total && d.speed > 0 ? (d.total - d.received) / d.speed : 0;
  const time = !left ? '' : left < 60 ? ` · noch ${Math.ceil(left)} s` : ` · noch ${Math.ceil(left / 60)} min`;
  return d.total ? `${size(d.received)} von ${size(d.total)}${time}` : size(d.received);
}
