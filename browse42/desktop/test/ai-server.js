'use strict';
// Kleine KI-Attrappe für die Tests: spricht wie Claude und wie OpenAI, ohne Internet.
const http = require('node:http');
function aiServer({ answer = () => 'Alles **klar**.\n\n- Punkt eins\n- Punkt zwei', delay = 5 } = {}) {
  const calls = [];
  const server = http.createServer(async (q, s) => {
    let raw = ''; for await (const c of q) raw += c;
    const body = raw ? JSON.parse(raw) : null, path = q.url.split('?')[0], key = q.headers['x-api-key'] || (q.headers.authorization || '').replace('Bearer ', '') || q.headers['xi-api-key'];
    calls.push({ path, body, key, headers: q.headers });
    const json = (code, o) => { s.writeHead(code, { 'content-type': 'application/json' }); s.end(JSON.stringify(o)); };
    if (key !== 'richtig') return json(401, { type: 'error', error: { type: 'authentication_error', message: 'invalid key' } });
    if (path === '/v1/models' && q.headers['anthropic-version']) return json(200, { data: ['claude-opus-5-6', 'claude-haiku-5-5'].map((id) => ({ type: 'model', id, display_name: id, created_at: '2026-01-01T00:00:00Z' })), has_more: false, first_id: 'a', last_id: 'b' });
    if (path.endsWith('/models')) return json(200, { data: ['gpt-9', 'gpt-10.1', 'gpt-10.1-mini', 'gpt-4o-mini-tts', 'text-embedding-3'].map((id) => ({ id })) });
    if (path.endsWith('/audio/speech')) { s.writeHead(200, { 'content-type': 'audio/mpeg' }); return s.end(Buffer.from('mp3')); }
    const text = answer(body), parts = text.match(/[\s\S]{1,9}/g), wait = () => new Promise((r) => setTimeout(r, delay));
    s.writeHead(200, { 'content-type': 'text/event-stream' });
    if (path === '/v1/messages') {
      const ev = (type, o) => s.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...o })}\n\n`);
      ev('message_start', { message: { id: 'm', type: 'message', role: 'assistant', model: body.model, content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 1 } } });
      ev('content_block_start', { index: 0, content_block: { type: 'text', text: '' } });
      for (const p of parts) { ev('content_block_delta', { index: 0, delta: { type: 'text_delta', text: p } }); await wait(); }
      ev('content_block_stop', { index: 0 }); ev('message_delta', { delta: { stop_reason: 'end_turn', stop_sequence: null }, usage: { output_tokens: 9 } }); ev('message_stop', {});
      return s.end();
    }
    for (const p of parts) { s.write(`data: ${JSON.stringify({ choices: [{ delta: { content: p } }] })}\n\n`); await wait(); }
    s.end('data: [DONE]\n\n');
  });
  return new Promise((r) => server.listen(0, '127.0.0.1', () => { const url = `http://127.0.0.1:${server.address().port}`; r({ url, calls, urls: { claude: url, openai: url + '/v1', gemini: url + '/g', eleven: url }, close: () => { server.close(); server.closeAllConnections(); } }); }));
}
module.exports = { aiServer };
