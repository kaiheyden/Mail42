'use strict';
const test = require('node:test'), assert = require('node:assert');
const Module = require('node:module'), load = Module._load;
Module._load = function (n, ...r) { return n === 'electron' ? { app: {}, dialog: {} } : load.call(this, n, ...r); };
const { teamOf, choose } = require('../../src/main/passkeys');

test('Team steht im Profil', () => {
  assert.equal(teamOf('0\x82..<key>TeamIdentifier</key>\n\t<array>\n\t\t<string>AB12CD34EF</string>\n\t</array>'), 'AB12CD34EF');
  assert.equal(teamOf('nichts'), '');
});
test('Passkey: einer direkt, mehrere mit Frage, Abbruch ohne Antwort', async () => {
  const two = { relyingPartyId: 'example.org', accounts: [{ credentialId: 'a', name: 'kai' }, { credentialId: 'b' }] };
  assert.equal(await choose({ accounts: [{ credentialId: 'a' }] }), 'a');
  assert.equal(await choose(two, null, async (o) => { assert.deepEqual(o.buttons, ['kai', 'Ohne Namen', 'Abbrechen']); return { response: 1 }; }), 'b');
  assert.equal(await choose(two, null, async () => ({ response: 2 })), undefined);
});
