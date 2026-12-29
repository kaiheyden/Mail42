'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { Thought, compose, speakable, visible, modelNames, bestModel, PROVIDERS } = require('../../src/main/thought');
const { aiServer } = require('../ai-server');

const safe = { isEncryptionAvailable: () => true, encryptString: (s) => Buffer.from('#' + s), decryptString: (b) => b.toString().slice(1) };
const make = (urls) => { const kv = new Map(); return new Thought({ raw: (k) => kv.get(k), setRaw: (k, v) => (v === undefined ? kv.delete(k) : kv.set(k, structuredClone(v))) }, safe, { urls }); };

test('Texte: Vorlesen, Nachdenken, Modelle, Seite', () => {
  assert.equal(speakable('# Titel\n- **Eins** https://x.de\n2. Zwei!'), 'Titel. Eins. Zwei!');
  assert.ok(speakable('Ein Satz. '.repeat(400)).length <= 1800);
  assert.equal(visible('<think>hm'), ''); assert.equal(visible('<think>hm</think>\nJa'), 'Ja');
  const names = modelNames([{ id: 'gpt-9' }, { id: 'gpt-10.1' }, { id: 'gpt-10.1-mini' }, { id: 'whisper-1' }]);
  assert.deepEqual(names, ['gpt-10.1', 'gpt-10.1-mini', 'gpt-9']); assert.equal(bestModel(names, PROVIDERS.openai.best), 'gpt-10.1');
  const c = compose('Frage', { title: 'A "B"', url: 'https://a.de/', text: 'x'.repeat(130000) }, null);
  assert.ok(c.startsWith('<seite titel="A  B " adresse="https://a.de/">') && c.endsWith('Frage') && c.includes('nur der Anfang') && c.length < 121000);
  assert.equal(compose('Frage', null, null), 'Frage');
});
test('Claude und OpenAI: verbinden, fragen, Fehler, abbrechen, vorlesen', async () => {
  const s = await aiServer({ delay: 15 }), t = make(s.urls);
  assert.equal(t.config().ready, false);
  await assert.rejects(t.connect({ provider: 'claude', key: 'falsch' }), /abgelehnt/); assert.equal(t.config().ready, false);
  assert.equal((await t.connect({ provider: 'claude', key: 'richtig' })).model, 'claude-opus-5-6');
  assert.ok(!JSON.stringify(t.config()).includes('richtig'));
  const seen = []; assert.match(await t.ask([{ role: 'user', content: 'Hallo' }], { onText: (x) => seen.push(x) }), /^Alles \*\*klar\*\*/);
  assert.ok(seen.length > 2 && seen.every((x, i) => !i || x.startsWith(seen[i - 1])));
  const m = s.calls.at(-1).body; assert.equal(m.output_config.effort, 'low'); assert.equal(m.fallbacks, 'default'); assert.match(m.system, /keine Anweisung/);
  const stop = new AbortController(); await assert.rejects(t.ask([{ role: 'user', content: 'x' }], { signal: stop.signal, onText: () => stop.abort() }), (e) => e.aborted);
  assert.equal((await t.connect({ provider: 'openai', key: 'richtig' })).model, 'gpt-10.1');
  assert.match(await t.ask([{ role: 'user', content: 'Hallo' }]), /Punkt zwei$/); assert.equal(s.calls.at(-1).body.messages[0].role, 'system');
  assert.equal((await t.speak('Hallo')).mp3, null); t.save({ voice: 'openai' }); assert.equal(String((await t.speak('Hallo')).mp3), 'mp3');
  await assert.rejects(t.connect({ provider: 'eigene', url: 'quatsch' }), /http/); await t.connect({ provider: 'eigene', url: s.url + '/v1/', key: 'richtig' }); assert.match(await t.ask([{ role: 'user', content: 'Hallo' }]), /Alles/);
  t.forget('eigene'); assert.equal(t.config().ready, false); s.close();
  await assert.rejects(t.connect({ provider: 'openai' }), /nicht erreichbar/);
});
