'use strict';
// Links aus Mail42: Mail42 sagt dazu, in welchem Konto die Mail liegt, Browse42 öffnet sie im passenden Arbeitsbereich.
// browse42-mail://open?account=<Mailadresse>&url=<Webadresse>. Mehr als eine Webseite öffnen kann so ein Link nicht.
const { isWeb } = require('./urls');

const SCHEME = 'browse42-mail:';
const isMailLink = (text) => typeof text === 'string' && text.toLowerCase().startsWith(SCHEME);
function parse(text) {
  if (!isMailLink(text) || text.length > 16000) return null;
  let u; try { u = new URL(text); } catch { return null; }
  const url = u.searchParams.get('url') || '', account = (u.searchParams.get('account') || '').trim().toLowerCase();
  let web; try { web = new URL(url); } catch { return null; }
  if (!isWeb(web.href)) return null;
  return { url: web.href, account: account.length <= 254 && /^[^\s@<>"]+@[^\s@<>"]+$/.test(account) ? account : '' };
}
/** Erster Vorschlag, bis Kai etwas anderes einstellt. */
const guess = (account) => (account.split('@')[1]?.includes('klug') ? 'klug' : 'privat');
module.exports = { SCHEME, isMailLink, parse, guess };
