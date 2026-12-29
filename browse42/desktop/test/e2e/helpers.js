'use strict';
const { artikel } = require('../artikel');
const http = require('node:http');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { _electron } = require('playwright');

const ROOT = path.join(__dirname, '../..');

/** Kleiner Webserver mit Testseiten. Alles läuft lokal, ohne Internet. */
function site() {
  const hits = [];
  const html = (t, b) => `<!doctype html><meta charset=utf-8><title>${t}</title>${b}`;
  const server = http.createServer((q, s) => {
    hits.push(q.url);
    const u = new URL(q.url, 'http://x');
    const send = (body, type = 'text/html') => { s.writeHead(200, { 'content-type': type, 'cache-control': 'no-store' }); s.end(body); };
    if (u.pathname === '/login') return send(html('Anmelden', '<form method=post action=/drin><input name=username autocomplete=username><input name=password type=password><button>Los</button></form>'));
    if (u.pathname === '/code') return send(html('Code', '<form><label>Bestätigungscode <input id=c></label></form><p>' + Array.from({ length: 6 }, (_x, i) => `<input class=z maxlength=1 name=otp-${i} style=width:30px>`).join('') + '</p>'));
    if (u.pathname === '/drin') return send(html('Drin', '<h1>Willkommen</h1>'));
    if (u.pathname === '/datei.bin') { s.writeHead(200, { 'content-type': 'application/octet-stream', 'content-disposition': 'attachment; filename="Bericht.bin"' }); return s.end(Buffer.alloc(50000, 1)); }
    if (u.pathname === '/fenster') return send(html('Fenster', '<a id=neu href=/zwei target=_blank>neu</a><button id=auf onclick="w=window.open(\'/popup\')">auf</button><script>onmessage=e=>document.title=e.data</script>'));
    if (u.pathname === '/popup') return send(html('Popup', '<script>opener&&opener.postMessage("Gruss","*")</script>'));
    if (u.pathname === '/geheim') { if (!q.headers.authorization) { s.writeHead(401, { 'www-authenticate': 'Basic realm="Test"' }); return s.end('nein'); } return send(html('Offen ' + Buffer.from(q.headers.authorization.slice(6), 'base64'), '')); }
    if (u.pathname === '/standort') return send(html('Standort', '<button id=go onclick="Notification.requestPermission().then(r=>document.title=r)">x</button>'));
    const wall = (id, buttons) => `<div id="${id}" role="dialog" style="position:fixed;bottom:0;left:0;right:0;height:240px;background:#eee;z-index:999"><h2>Wir verwenden Cookies</h2><p>Wir und unsere Partner nutzen Cookies und ähnliche Techniken, um Inhalte zu personalisieren. Deine Einwilligung kannst du jederzeit widerrufen.</p>${buttons.map(([t, x]) => `<button ${x || ''} onclick="document.title='${t}';this.parentNode.remove()">${t}</button>`).join('')}</div>`;
    if (u.pathname === '/kekse') return send(html('Kekse', '<h1>Text</h1>' + wall('hinweis', [['Alle akzeptieren'], ['Alle ablehnen']])));
    if (u.pathname === '/kekse-nur-ja') return send(html('Nur ja', '<h1>Text</h1>' + wall('hinweis', [['Alle akzeptieren'], ['Einstellungen']])));
    if (u.pathname === '/kekse-bekannt') return send(html('Bekannt', '<h1>Text</h1><div id="onetrust-consent-sdk">' + wall('onetrust-banner-sdk', [['Zustimmen', 'id="onetrust-accept-btn-handler"'], ['Abgelehnt', 'id="onetrust-reject-all-handler"']]) + '</div>'));
    if (u.pathname === '/artikel') { s.setHeader('content-security-policy', "style-src 'none'; script-src 'none'; require-trusted-types-for 'script'"); return send(html('Zweiundvierzig', artikel())); }
    if (u.pathname === '/boese') return send(html('Boese', '<a id=a href="browse42://einstellungen/">x</a><iframe src="browse42://passwoerter/"></iframe>'));
    return send(html('Seite ' + u.pathname, `<h1>Hallo ${u.pathname}</h1><p>Wort Wort Wort</p><img src="/ads/banner.js?ad=1"><a href=/zwei id=zwei>zwei</a>`));
  });
  return new Promise((r) => server.listen(0, '127.0.0.1', () => r({ url: `http://127.0.0.1:${server.address().port}`, hits, close: () => server.close() })));
}
async function launch({ dir = fs.mkdtempSync(path.join(os.tmpdir(), 'b42-')), args = [], env = {} } = {}) {
  const e = { ...process.env, BROWSE42_TEST: '1', ...env }; delete e.NODE_OPTIONS;
  const app = await _electron.launch({ executablePath: process.env.BROWSE42_EXE || require('electron'), args: [...(process.env.BROWSE42_EXE ? [] : [ROOT]), ...(process.platform === 'linux' ? ['--no-sandbox', '--password-store=basic'] : []),
    // Ohne diesen Schalter fragt der Mac beim ersten Verschlüsseln nach dem Schlüsselbund, und im Test antwortet niemand.
    ...(process.platform === 'darwin' ? ['--use-mock-keychain'] : []), `--data-dir=${dir}`, ...args], env: e });
  process.once('exit', () => { try { app.process().kill('SIGKILL'); } catch { /* schon beendet */ } });
  const log = []; app.process().stderr.on('data', (d) => { log.push(String(d)); if (/Unerwarteter Fehler/.test(d)) console.error(String(d)); });
  const shell = await until(() => app.windows().find((p) => p.url() === 'browse42://ui/shell.html'));
  await shell.waitForFunction(() => document.querySelectorAll('.tab').length > 0);
  await until(async () => app.windows().some((p) => p.url().includes('slot=popover')));
  const main = (fn, a) => app.evaluate(({ app: _a }, [src, x]) => (0, eval)(`(${src})`)(process.mainModule?.exports.browser ?? globalThis.browse42, x), [fn.toString(), a]);
  return { app, shell, dir, log, main, overlay: (s) => app.windows().find((p) => p.url().includes('slot=' + s)), page: (part) => until(() => app.windows().find((p) => p.url().includes(part) && !p.url().includes('ui/'))) };
}
async function until(fn, ms = 10000) {
  const end = Date.now() + ms; let v;
  for (;;) { try { v = await fn(); } catch (e) { v = null; if (Date.now() > end) throw e; } if (v) return v; if (Date.now() > end) throw new Error('Zeit abgelaufen: ' + fn); await new Promise((r) => setTimeout(r, 60)); }
}
module.exports = { site, launch, until, ROOT };
