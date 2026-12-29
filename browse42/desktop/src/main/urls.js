'use strict';
// Reine Hilfen rund um Adressen, ohne Electron, damit sie sich einzeln testen lassen.
const { getDomain } = require('tldts');

const ENGINES = {
  google: { name: 'Google', search: 'https://www.google.com/search?q=%s', suggest: 'https://suggestqueries.google.com/complete/search?client=chrome&hl=de&q=%s' },
  duckduckgo: { name: 'DuckDuckGo', search: 'https://duckduckgo.com/?q=%s', suggest: 'https://duckduckgo.com/ac/?type=list&q=%s' },
  startpage: { name: 'Startpage', search: 'https://www.startpage.com/do/search?q=%s', suggest: null },
  ecosia: { name: 'Ecosia', search: 'https://www.ecosia.org/search?q=%s', suggest: 'https://ac.ecosia.org/?type=list&q=%s' },
  bing: { name: 'Bing', search: 'https://www.bing.com/search?q=%s', suggest: 'https://api.bing.com/osjson.aspx?query=%s' },
};

const INTERNAL = 'browse42:';
const IPV4 = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/;

function parse(text) {
  try { return new URL(text); } catch { return null; }
}

/** Geräte im eigenen Netz (Router, Kameras, Rekorder) sprechen meist nur http. */
function isLocalHost(host) {
  const h = host.toLowerCase().replace(/^\[|\]$/g, '');
  if (h === 'localhost' || h.endsWith('.localhost') || h.endsWith('.local') || h.endsWith('.lan') || h.endsWith('.home') || h.endsWith('.internal') || h === 'fritz.box' || h.endsWith('.fritz.box')) return true;
  if (h === '::1' || /^f[cd][0-9a-f]{2}:/.test(h) || h.startsWith('fe80:')) return true;
  const m = IPV4.exec(h);
  if (!m) return false;
  const [a, b] = [Number(m[1]), Number(m[2])];
  return a === 10 || a === 127 || (a === 192 && b === 168) || (a === 172 && b >= 16 && b <= 31) || (a === 169 && b === 254);
}

function searchUrl(text, engine) {
  return (ENGINES[engine] || ENGINES.google).search.replace('%s', encodeURIComponent(text));
}

/**
 * Aus einer Eingabe wird eine Adresse: echte Adressen direkt, alles andere als Suche.
 * `guessed` heißt: https wurde nur angenommen, bei Fehlschlag darf http versucht werden.
 */
function resolveInput(input, engine = 'google') {
  const text = String(input || '').trim();
  if (!text) return null;
  if (/^(https?|file|browse42|view-source|about|data|blob):/i.test(text)) {
    const inner = text.replace(/^view-source:/i, '');
    if (/^(javascript|data|blob):/i.test(inner)) return { url: searchUrl(text, engine), search: true };
    if (parse(inner)) return { url: /^view-source:/i.test(text) ? 'view-source:' + inner : parse(inner).href };
    return { url: searchUrl(text, engine), search: true };
  }
  if (!/\s/.test(text) && !text.includes('@') && !/^[a-z][a-z0-9+.-]*:(?!\d)/i.test(text)) {
    const host = text.split(/[/?#]/)[0];
    const bare = host.replace(/:\d+$/, '');
    const looksLikeHost = isLocalHost(bare) || IPV4.test(bare) || /^\[[0-9a-f:]+\]$/i.test(bare)
      || (/^[^.\s]+(\.[^.\s]+)+$/.test(bare) && !!getDomain(bare) && isKnownSuffix(bare));
    if (looksLikeHost) {
      const local = isLocalHost(bare) || IPV4.test(bare);
      const u = parse((local ? 'http://' : 'https://') + text);
      if (u) return { url: u.href, guessed: !local };
    }
  }
  return { url: searchUrl(text, engine), search: true };
}

function isKnownSuffix(host) {
  const { parse: p } = require('tldts');
  return p(host).isIcann === true || p(host).isPrivate === true;
}

function hostOf(url) {
  const u = parse(url);
  return u ? u.hostname : '';
}

/** Registrierbare Domain (example.co.uk); auf geteilten Diensten wie github.io zählt der einzelne Nutzer. */
function siteOf(url) {
  const h = hostOf(url);
  return getDomain(h, { allowPrivateDomains: true }) || h;
}

/** Adresse so zeigen, wie Menschen sie lesen. */
function prettyUrl(url) {
  if (!url) return '';
  if (url.startsWith(INTERNAL)) return url.startsWith('browse42://start') ? '' : url.replace(/\/$/, '');
  let s = url.replace(/^https:\/\//, '').replace(/^www\./, '');
  if (/^[^/?#]+\/$/.test(s)) s = s.slice(0, -1);
  try { return decodeURI(s).replace(/[\s\u200b-\u200f\u202a-\u202e\u2066-\u2069]/g, encodeURIComponent); } catch { return s; }
}

const isWeb = (url) => /^https?:\/\//i.test(url || '');
const isInternal = (url) => (url || '').startsWith(INTERNAL + '//');

module.exports = { ENGINES, resolveInput, searchUrl, hostOf, siteOf, prettyUrl, isWeb, isInternal, isLocalHost };
