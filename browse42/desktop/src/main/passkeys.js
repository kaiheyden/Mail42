'use strict';
// Passkeys mit Touch ID am Mac. macOS erlaubt das nur einer von Apple unterschriebenen App mit eingebettetem Profil
// (build/mac-apple.sh). Fehlt es, bleibt alles wie zuvor: Sicherheitsschlüssel am USB-Anschluss gehen immer.
// Windows Hello bringt Chromium selbst mit.
const { app, dialog } = require('electron');
const fs = require('node:fs'), path = require('node:path');

/** Team aus dem eingebetteten Profil, leer = keins da. */
function teamOf(profile) { return /<key>TeamIdentifier<\/key>\s*<array>\s*<string>([A-Z0-9]{10})<\/string>/.exec(profile)?.[1] ?? ''; }

function setup() {
  if (process.platform !== 'darwin' || !app.isPackaged) return false;
  try {
    const team = teamOf(fs.readFileSync(path.join(process.resourcesPath, '..', 'embedded.provisionprofile'), 'latin1'));
    if (!team) return false;
    app.configureWebAuthn({ touchID: { keychainAccessGroup: `${team}.de.klug.browse42.webauthn`, promptReason: 'dich bei $1 anmelden' } });
    return true;
  } catch { return false; }
}

/** Mehrere Passkeys für dieselbe Seite: fragen, welcher. Ohne Antwort wird die Anfrage abgebrochen. */
async function choose({ relyingPartyId, accounts }, win, ask = dialog.showMessageBox) {
  if (accounts.length < 2) return accounts[0]?.credentialId;
  const names = accounts.map((a) => a.name || a.displayName || 'Ohne Namen');
  const o = { type: 'question', message: 'Mit welchem Konto anmelden?', detail: relyingPartyId, buttons: [...names, 'Abbrechen'], cancelId: names.length, defaultId: 0, noLink: true };
  const { response } = await (win ? ask(win, o) : ask(o));
  return accounts[response]?.credentialId;
}

module.exports = { setup, choose, teamOf };
