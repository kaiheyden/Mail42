'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { resolveInput, prettyUrl, siteOf, isLocalHost } = require('../../src/main/urls');

test('Adressen werden geöffnet, alles andere gesucht', () => {
  const open = { 'heise.de': 'https://heise.de/', 'www.bbc.co.uk/news': 'https://www.bbc.co.uk/news', '192.168.178.1': 'http://192.168.178.1/', '192.168.1.5:8080/x': 'http://192.168.1.5:8080/x', 'fritz.box': 'http://fritz.box/', 'localhost:3000': 'http://localhost:3000/', 'http://a.de/x': 'http://a.de/x', 'müller.de': 'https://xn--mller-kva.de/', ' heise.de ': 'https://heise.de/' };
  for (const [i, u] of Object.entries(open)) assert.equal(resolveInput(i).url, u, i);
  for (const i of ['wetter', 'wie spät ist es', 'node.js', 'kai@example.de', '1.5', 'javascript:alert(1)', 'data:text/html,x', 'was ist 3.5 + 4', 'site:heise.de ssd', 'C++']) assert.equal(resolveInput(i).search, true, i);
  assert.equal(resolveInput('  '), null);
  assert.equal(resolveInput('c++ & c#').url, 'https://www.google.com/search?q=c%2B%2B%20%26%20c%23');
});
test('Nur geratenes https darf auf http zurückfallen', () => {
  assert.equal(resolveInput('heise.de').guessed, true);
  assert.ok(!resolveInput('https://heise.de').guessed);
});
test('Lesbare Adressen, ohne Verwechslungstricks', () => {
  assert.equal(prettyUrl('https://www.heise.de/'), 'heise.de');
  assert.equal(prettyUrl('http://heise.de/a'), 'http://heise.de/a');
  assert.equal(prettyUrl('https://de.wikipedia.org/wiki/M%C3%BCnchen'), 'de.wikipedia.org/wiki/München');
  assert.ok(!prettyUrl('https://a.de/%E2%80%AEgpj').includes('\u202e'));
  assert.equal(prettyUrl('browse42://start/'), '');
});
test('Seiten auf geteilten Diensten bleiben getrennt', () => {
  assert.equal(siteOf('https://a.b.example.co.uk/'), 'example.co.uk');
  assert.notEqual(siteOf('https://eins.github.io'), siteOf('https://zwei.github.io'));
});
test('Lokale Netze', () => {
  for (const h of ['10.0.0.1', '172.20.1.1', '192.168.0.9', 'nas.local', '::1']) assert.ok(isLocalHost(h), h);
  for (const h of ['172.32.0.1', '8.8.8.8', 'example.com', 'local.de']) assert.ok(!isLocalHost(h), h);
});
