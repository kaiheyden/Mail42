'use strict';
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');

const decode = (s) => s.replace(/&(amp|lt|gt|quot|#39|#(\d+));/g, (m, n, d) => ({ amp: '&', lt: '<', gt: '>', quot: '"', '#39': "'" })[n] ?? String.fromCodePoint(Number(d)));

/** Lesezeichen-Datei (HTML), wie sie Chrome, Safari, Firefox und Edge exportieren. */
function parseBookmarksHtml(html) {
  const out = [], folders = [];
  let pending = null;
  const re = /<h3[^>]*>([\s\S]*?)<\/h3>|<a\s[^>]*?href="([^"]*)"[^>]*>([\s\S]*?)<\/a>|<dl[^>]*>|<\/dl>/gi;
  for (let m; (m = re.exec(html));) {
    const tag = m[0].toLowerCase();
    if (tag.startsWith('<h3')) pending = decode(m[1].replace(/<[^>]+>/g, '').trim());
    else if (tag.startsWith('<a')) {
      const url = decode(m[2]);
      if (/^https?:/i.test(url)) out.push({ url, title: decode(m[3].replace(/<[^>]+>/g, '').trim()) || url, folder: folders.filter(Boolean).slice(-1)[0] || '' });
    } else if (tag.startsWith('<dl')) { folders.push(pending || ''); pending = null; } else folders.pop();
  }
  return out;
}

/** Chromes eigene Bookmarks-Datei (JSON). Einträge direkt in der Leiste bleiben ohne Ordner. */
function parseChromeBookmarks(json) {
  const out = [];
  const walk = (node, folder) => {
    if (node.type === 'url' && /^https?:/i.test(node.url || '')) out.push({ url: node.url, title: node.name || node.url, folder });
    for (const child of node.children || []) walk(child, child.type === 'folder' ? child.name || folder : folder);
  };
  const roots = JSON.parse(json).roots || {};
  for (const [key, node] of Object.entries(roots)) if (node && node.children) walk(node, key === 'bookmark_bar' ? '' : node.name || '');
  return out;
}

function chromeProfiles(home = os.homedir(), platform = process.platform, env = process.env) {
  const bases = platform === 'darwin'
    ? [['Chrome', 'Library/Application Support/Google/Chrome'], ['Edge', 'Library/Application Support/Microsoft Edge'], ['Brave', 'Library/Application Support/BraveSoftware/Brave-Browser']].map(([n, p]) => [n, path.join(home, p)])
    : platform === 'win32'
      ? [['Chrome', 'Google/Chrome/User Data'], ['Edge', 'Microsoft/Edge/User Data'], ['Brave', 'BraveSoftware/Brave-Browser/User Data']].map(([n, p]) => [n, path.join(env.LOCALAPPDATA || path.join(home, 'AppData/Local'), p)])
      : [['Chrome', '.config/google-chrome'], ['Chromium', '.config/chromium']].map(([n, p]) => [n, path.join(home, p)]);
  const found = [];
  for (const [name, base] of bases) {
    let dirs = [];
    try { dirs = fs.readdirSync(base).filter((d) => d === 'Default' || /^Profile \d+$/.test(d)); } catch { continue; }
    for (const d of dirs) {
      const file = path.join(base, d, 'Bookmarks');
      if (fs.existsSync(file)) found.push({ name: dirs.length > 1 ? `${name} (${d === 'Default' ? 'Hauptprofil' : d})` : name, file });
    }
  }
  return found;
}

module.exports = { parseBookmarksHtml, parseChromeBookmarks, chromeProfiles };
