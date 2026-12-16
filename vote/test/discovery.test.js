import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cleanDiscovery, generate, reserve } from '../src/discovery.js';
import { handle } from '../src/worker.js';

const topics = ['cooking', 'astronomy'];
const candidate = { id: 'abcdef12345', title: 'A recipe', days: 7, newChannel: true };
const respond = values => async (url, options) => {
  assert.equal(options.redirect, 'manual');
  assert.match(url, /gemini-3\.8-flash:generateContent$/);
  assert.equal(options.headers['x-goog-api-key'], 'test');
  assert.ok(!options.body.includes('privateName'));
  return Response.json({ candidates: [{ content: { parts: [{ text: JSON.stringify(values) }] } }] });
};

test('discovery drops extra fields, oversized summaries and unexpected candidate data', () => {
  assert.deepEqual(cleanDiscovery({ topics, privateName: 'Jo' }), { topics });
  assert.equal(cleanDiscovery({ topics: Array(11).fill('music') }), null);
  assert.equal(cleanDiscovery({ topics, candidates: [{ ...candidate, days: 500 }] }), null);
  assert.equal(cleanDiscovery({ topics, candidates: Array(25).fill(candidate) }), null);
});

test('only two searches and distinct supplied video IDs survive', async () => {
  const searches = await generate({ topics }, 'test', respond(['foo', 'foo', 'bar', 'third']));
  assert.deepEqual(searches, ['foo', 'bar']);
  const ranked = await generate({ topics, candidates: [candidate] }, 'test',
    respond(['fakevideo00', candidate.id, candidate.id]));
  assert.deepEqual(ranked, [candidate.id]);
});

test('global counter fails closed at daily and monthly caps', () => {
  const storage = { kv: new Map(), transactionSync: fn => fn() };
  storage.kv.put = storage.kv.set;
  for (let day = 1; day <= 10; day++) {
    const date = Date.UTC(2026, 11, day);
    for (let i = 0; i < 20; i++) assert.equal(reserve(storage, date), true);
    assert.equal(reserve(storage, date), false);
  }
  assert.equal(reserve(storage, Date.UTC(2026, 11, 11)), false);
  assert.equal(reserve(storage, Date.UTC(2027, 0, 1)), true);
});

test('missing configuration, invalid access and exhausted budget never reach Gemini', async () => {
  const env = { GEMINI_API_KEY: 'test', DISCOVERY_ACCESS: 'host', VOTE_SESSION: {
    idFromName: s => s, get: () => ({ fetch: () => new Response(null, { status: 429 }) })
  } };
  const call = (settings, key) => handle(new Request('https://vote.ryanhq.me/api/discovery', {
    method: 'POST', headers: { Authorization: 'Bearer ' + key }, body: JSON.stringify({ topics })
  }), settings, { create: async () => true });
  assert.equal((await call({}, 'host')).status, 503);
  assert.equal((await call(env, 'wrong')).status, 401);
  const response = await call(env, 'host');
  assert.equal(response.status, 429);
  assert.equal(response.headers.get('Cache-Control'), 'no-store');
});
