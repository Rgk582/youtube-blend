import { test } from 'node:test';
import assert from 'node:assert/strict';
import { makeCode, verifyCode, randomBase64url, KEY_RE } from '../src/codes.js';
import { cleanThumb, cleanName, handle } from '../src/worker.js';
import { candidates, vid, makeEnv, client, stubLimiters, joinId, CODE_KEY, T0 } from './helpers.js';

const DAY = 24 * 60 * 60 * 1000;

async function started(n = 3, opts) {
  const ctx = makeEnv(opts);
  const limiters = stubLimiters();
  const api = client(ctx.env, limiters);
  const res = await api('POST', '/api/sessions', { body: { candidates: candidates(n) } });
  assert.equal(res.status, 200);
  return { ...ctx, api, limiters, ...res.body };
}

test('create returns code, hostKey, url and expiresAt', async () => {
  const { code, hostKey, url, expiresAt } = await started();
  assert.match(code, /^[A-Za-z0-9_-]{32}$/);
  assert.match(hostKey, KEY_RE);
  assert.equal(url, `https://vote.ryanhq.me/s/${code}`);
  assert.equal(expiresAt, T0 + DAY);
});

test('codes: signed codes verify; malformed, unsigned and wrong-key codes do not', async () => {
  const code = await makeCode(CODE_KEY);
  assert.equal(await verifyCode(CODE_KEY, code), true);
  assert.equal(await verifyCode('other key', code), false);
  const flipped = code.slice(0, 31) + (code[31] === 'A' ? 'B' : 'A');
  assert.equal(await verifyCode(CODE_KEY, flipped), false);
  for (const bad of ['', 'short', code + 'x', code.replace(/./, '!'), 42, null]) assert.equal(await verifyCode(CODE_KEY, bad), false);
  assert.match(randomBase64url(), KEY_RE);
});

test('codes: malformed and unsigned codes get 404 without touching the namespace', async () => {
  const { env, calls } = makeEnv();
  const api = client(env);
  const unsigned = randomBase64url(24);
  for (const code of ['nope', unsigned, `${unsigned}x`]) {
    const res = await api('GET', `/api/sessions/${code}/state`);
    assert.equal(res.status, 404);
    const join = await api('POST', `/api/sessions/${code}/join`, { body: { name: 'A', joinId: joinId(1) } });
    assert.equal(join.status, 404);
  }
  assert.deepEqual(calls, { idFromName: 0, get: 0 });
});

test('validation: candidates', async () => {
  const { env } = makeEnv();
  const api = client(env, stubLimiters({ create: 1000, keyed: 1000, anon: 1000 }));
  const create = list => api('POST', '/api/sessions', { body: { candidates: list } });
  const one = patch => [{ ...candidates(1)[0], ...patch }];
  for (const id of ['short', 'abcdefghijk!', 'abcdefghijkl', 12]) assert.equal((await create(one({ id }))).status, 400, `id ${id}`);
  assert.equal((await create(one({ title: 'x'.repeat(201) }))).status, 400);
  assert.equal((await create(one({ channel: 'x'.repeat(201) }))).status, 400);
  assert.equal((await create(one({ title: 'x'.repeat(200), channel: 'y'.repeat(200) }))).status, 200);
  assert.equal((await create([])).status, 400);
  assert.equal((await create(candidates(16))).status, 400);
  assert.equal((await create(one({ rank: 0 }))).status, 400);
});

test('validation: thumbnails outside ytimg.com over https are dropped', () => {
  assert.equal(cleanThumb('https://i.ytimg.com/vi/x/mqdefault.jpg'), 'https://i.ytimg.com/vi/x/mqdefault.jpg');
  assert.equal(cleanThumb('https://i9.ytimg.com/vi/x/default.jpg'), 'https://i9.ytimg.com/vi/x/default.jpg');
  for (const bad of ['http://i.ytimg.com/a.jpg', 'https://evil.com/a.jpg', 'https://ytimg.com.evil.com/a.jpg',
    'https://evilytimg.com/a.jpg', 'https://user@i.ytimg.com/a.jpg', 'https://i.ytimg.com:8443/a.jpg', 'javascript:alert(1)', 7, null]) {
    assert.equal(cleanThumb(bad), null, String(bad));
  }
});

test('validation: names are trimmed, stripped of control characters and 1 to 24 characters', () => {
  assert.equal(cleanName('  Sam\u0007 \n'), 'Sam');
  assert.equal(cleanName('x'.repeat(24)), 'x'.repeat(24));
  assert.equal(cleanName('😀'.repeat(24)), '😀'.repeat(24));
  for (const bad of ['', '   ', '\u0000\u0001', 'x'.repeat(25), 5, null]) assert.throws(() => cleanName(bad));
});

test('validation: join, scores, joinId, oversized and broken bodies', async () => {
  const { api, code } = await started();
  const join = body => api('POST', `/api/sessions/${code}/join`, { body });
  for (const id of ['', 'abc', `${'a'.repeat(21)}B`, `${'a'.repeat(22)}`, `${'a'.repeat(21)}A=`, 'a'.repeat(21) + '+', 5]) {
    assert.equal((await join({ name: 'Sam', joinId: id })).status, 400, `joinId ${id}`);
  }
  assert.equal((await join({ name: '', joinId: joinId(1) })).status, 400);
  assert.equal((await join({ name: 'x'.repeat(25), joinId: joinId(1) })).status, 400);
  const big = await api('POST', `/api/sessions/${code}/join`, { raw: JSON.stringify({ name: 'Sam', joinId: joinId(1), pad: 'x'.repeat(16 * 1024) }) });
  assert.equal(big.status, 413);
  assert.equal((await api('POST', `/api/sessions/${code}/join`, { raw: '{not json' })).status, 400);
  assert.equal((await api('POST', `/api/sessions/${code}/join`, { raw: '[1]' })).status, 400);

  const ok = await join({ name: ' Sam ', joinId: joinId(1) });
  assert.equal(ok.status, 200);
  const key = ok.body.voterKey;
  assert.match(key, KEY_RE);
  const v = ok.body.view;
  assert.equal(v.phase, 'swipe');
  const vote = await api('POST', `/api/sessions/${code}/vote`, { key, body: { round: v.round, seq: 1, videoId: vid(1), yes: true } });
  assert.equal(vote.status, 200);
  assert.equal(vote.body.me.answers[vid(1)].yes, true);
  assert.equal((await api('POST', `/api/sessions/${code}/vote`, { key, body: { round: v.round, seq: 2, videoId: vid(1), yes: 'yes' } })).status, 400);
  assert.equal((await api('POST', `/api/sessions/${code}/rate`, { key, body: { round: v.round, seq: 1, videoId: vid(1), score: 5 } })).status, 409);
  assert.equal((await api('GET', `/api/sessions/${code}/join`)).status, 405);
  assert.equal((await api('GET', `/api/sessions/${code}/nope`)).status, 404);
});

test('join retried with the same joinId after a lost response returns the same voter', async () => {
  const { api, code, hostKey } = await started();
  const a = await api('POST', `/api/sessions/${code}/join`, { body: { name: 'Sam', joinId: joinId(1) } });
  const b = await api('POST', `/api/sessions/${code}/join`, { body: { name: 'Sam', joinId: joinId(1) } });
  assert.equal(a.body.voterKey, b.body.voterKey);
  const host = await api('GET', `/api/sessions/${code}/state`, { key: hostKey });
  assert.equal(host.body.counts.joined, 1);
});

test('keys: role checks and unknown keys', async () => {
  const { api, code, hostKey } = await started();
  const { body: { voterKey } } = await api('POST', `/api/sessions/${code}/join`, { body: { name: 'Sam', joinId: joinId(1) } });
  assert.equal((await api('POST', `/api/sessions/${code}/close-round`, { key: voterKey, body: { round: 1 } })).status, 401);
  assert.equal((await api('POST', `/api/sessions/${code}/end`, { key: voterKey })).status, 401);
  assert.equal((await api('POST', `/api/sessions/${code}/vote`, { key: hostKey, body: { round: 1, seq: 1, videoId: vid(1), yes: true } })).status, 401);
  assert.equal((await api('GET', `/api/sessions/${code}/state`, { key: randomBase64url() })).status, 401);
  assert.equal((await api('GET', `/api/sessions/${code}/state`, { key: 'not a key' })).status, 401);
  const keyless = await api('GET', `/api/sessions/${code}/state`);
  assert.equal(keyless.status, 200);
  assert.equal(keyless.body.voters, undefined);
});

test('state with since: 204 when unchanged', async () => {
  const { api, code, hostKey } = await started();
  const first = await api('GET', `/api/sessions/${code}/state`, { key: hostKey });
  const same = await api('GET', `/api/sessions/${code}/state?since=${first.body.version}`, { key: hostKey });
  assert.equal(same.status, 204);
  assert.equal(same.body, null);
  await api('POST', `/api/sessions/${code}/join`, { body: { name: 'Sam', joinId: joinId(1) } });
  const changed = await api('GET', `/api/sessions/${code}/state?since=${first.body.version}`, { key: hostKey });
  assert.equal(changed.status, 200);
  assert.ok(changed.body.version > first.body.version);
});

test('end: always succeeds, idempotent, then join 404 and state reads ended', async () => {
  const { api, code, hostKey } = await started();
  const { body: { voterKey } } = await api('POST', `/api/sessions/${code}/join`, { body: { name: 'Sam', joinId: joinId(1) } });
  const end1 = await api('POST', `/api/sessions/${code}/end`, { key: hostKey });
  const end2 = await api('POST', `/api/sessions/${code}/end`, { key: hostKey });
  assert.equal(end1.status, 200);
  assert.equal(end2.status, 200);
  assert.equal(end2.body.phase, 'ended');
  assert.equal(end1.body.version, end2.body.version);
  assert.equal((await api('POST', `/api/sessions/${code}/join`, { body: { name: 'B', joinId: joinId(2) } })).status, 404);
  const voter = await api('GET', `/api/sessions/${code}/state`, { key: voterKey });
  assert.deepEqual(Object.keys(voter.body).sort(), ['expiresAt', 'phase', 'round', 'version']);
  assert.equal(voter.body.phase, 'ended');
  assert.equal((await api('POST', `/api/sessions/${code}/close-round`, { key: hostKey, body: { round: 1 } })).status, 404);
});

test('expiry: request after expiresAt deletes state and answers 404 even without the alarm', async () => {
  let now = T0;
  const { api, code, hostKey, objects } = await started(3, { now: () => now });
  const { storage } = objects.get(code);
  assert.equal(storage.alarm, T0 + DAY);
  now = T0 + DAY;
  const res = await api('GET', `/api/sessions/${code}/state`, { key: hostKey });
  assert.equal(res.status, 404);
  assert.equal(storage.data.size, 0);
  assert.equal((await api('GET', `/api/sessions/${code}/state`)).status, 404);
});

test('expiry: the alarm clears state with no visitor', async () => {
  const { code, objects } = await started();
  const { storage, object } = objects.get(code);
  await object.alarm();
  assert.equal(storage.data.size, 0);
  assert.equal(storage.alarm, null);
});

test('expiry: a failed deletion re-arms the alarm an hour later, and that alarm clears state', async () => {
  let now = T0 + DAY;
  const { code, objects } = await started(3, { now: () => now });
  const { storage, object } = objects.get(code);
  storage.failDeletes = 1;
  await assert.rejects(object.alarm());
  assert.equal(storage.alarm, now + 60 * 60 * 1000);
  assert.equal(storage.data.size, 1);
  now += 60 * 60 * 1000;
  await object.alarm();
  assert.equal(storage.data.size, 0);
});

test('expiry: a failed deletion during a request still answers 404 and re-arms', async () => {
  let now = T0;
  const { api, code, objects } = await started(3, { now: () => now });
  const { storage } = objects.get(code);
  now = T0 + DAY + 5;
  storage.failDeletes = 1;
  assert.equal((await api('GET', `/api/sessions/${code}/state`)).status, 404);
  assert.equal(storage.alarm, now + 60 * 60 * 1000);
});

test('headers on API and page responses', async () => {
  const { env } = makeEnv();
  const api = client(env);
  const page = await api('GET', '/s/anything');
  const res = await api('GET', '/api/sessions/x/state');
  for (const r of [page, res]) {
    assert.match(r.headers.get('Content-Security-Policy'), /default-src 'self'.*frame-ancestors 'none'/);
    assert.equal(r.headers.get('Referrer-Policy'), 'no-referrer');
    assert.equal(r.headers.get('X-Content-Type-Options'), 'nosniff');
  }
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
  assert.equal(page.body, 'asset /'); // every /s/<code> gets the same page
  assert.equal(page.headers.get('Set-Cookie'), null);
});

test('rate limit: session creation allows 5 per address, the 6th is 429', async () => {
  const { env } = makeEnv();
  const limiters = stubLimiters();
  const a = client(env, limiters, '198.51.100.1');
  for (let i = 0; i < 5; i++) assert.equal((await a('POST', '/api/sessions', { body: { candidates: candidates(1) } })).status, 200);
  assert.equal((await a('POST', '/api/sessions', { body: { candidates: candidates(1) } })).status, 429);
  const b = client(env, limiters, '198.51.100.2');
  assert.equal((await b('POST', '/api/sessions', { body: { candidates: candidates(1) } })).status, 200);
});

test('rate limit: 120 per key, separate per key, no address ceiling', async () => {
  const { api, code, hostKey, limiters, env } = await started();
  const voter = await api('POST', `/api/sessions/${code}/join`, { body: { name: 'Sam', joinId: joinId(1) } });
  limiters.reset();
  for (let i = 0; i < 120; i++) assert.equal((await api('GET', `/api/sessions/${code}/state`, { key: hostKey })).status, 200);
  const over = await api('GET', `/api/sessions/${code}/state`, { key: hostKey });
  assert.equal(over.status, 429);
  assert.equal(over.body.error, 'rate_limited');
  assert.equal((await api('GET', `/api/sessions/${code}/state`, { key: voter.body.voterKey })).status, 200);
  assert.equal((await api('GET', `/api/sessions/${code}/state`)).status, 200);
});

test('rate limit: 120 keyless per address, unknown keys count there too', async () => {
  const { api, code, limiters } = await started();
  limiters.reset();
  for (let i = 0; i < 119; i++) assert.equal((await api('GET', `/api/sessions/${code}/state`)).status, 200);
  assert.equal((await api('GET', `/api/sessions/${code}/state`, { key: randomBase64url() })).status, 401); // 120th
  assert.equal((await api('GET', `/api/sessions/${code}/state`)).status, 429);
  assert.equal((await api('GET', `/api/sessions/${code}/state`, { key: randomBase64url() })).status, 429);
});

test('rate limit: 30 voters and a host on one address, polling for a minute, never see 429', async () => {
  const { api, code, hostKey } = await started(15);
  const voters = [];
  for (let i = 1; i <= 30; i++) {
    const res = await api('GET', `/api/sessions/${code}/state`); // first keyless read
    assert.equal(res.status, 200);
    const j = await api('POST', `/api/sessions/${code}/join`, { body: { name: `P${i}`, joinId: joinId(i) } });
    assert.equal(j.status, 200);
    voters.push({ key: j.body.voterKey, seq: 0 });
  }
  const statuses = new Set();
  const poll = async key => statuses.add((await api('GET', `/api/sessions/${code}/state`, { key })).status);
  // One minute of 2 s polling: 30 polls each, plus 15 votes each and a few changed answers.
  let round = 1;
  for (let tick = 0; tick < 30; tick++) {
    await poll(hostKey);
    for (const [i, v] of voters.entries()) {
      await poll(v.key);
      if (tick < 15 || tick % 5 === 0) {
        v.seq += 1;
        const res = await api('POST', `/api/sessions/${code}/vote`, { key: v.key, body: { round, seq: v.seq, videoId: vid((tick % 15) + 1), yes: (i + tick) % 3 === 0 } });
        statuses.add(res.status);
      }
    }
  }
  const close = await api('POST', `/api/sessions/${code}/close-round`, { key: hostKey, body: { round } });
  statuses.add(close.status);
  assert.equal(close.body.phase, 'rating');
  round = close.body.round;
  for (const v of voters) {
    for (const f of close.body.finalists) {
      statuses.add((await api('POST', `/api/sessions/${code}/rate`, { key: v.key, body: { round, seq: 1, videoId: f.id, score: 7 } })).status);
    }
  }
  statuses.add((await api('POST', `/api/sessions/${code}/close-round`, { key: hostKey, body: { round } })).status);
  statuses.add((await api('POST', `/api/sessions/${code}/end`, { key: hostKey })).status);
  assert.deepEqual([...statuses], [200]);
});

test('rounds over HTTP: a retried close after a lost response does not close the next round', async () => {
  const { api, code, hostKey } = await started(3);
  const { body: { voterKey } } = await api('POST', `/api/sessions/${code}/join`, { body: { name: 'Sam', joinId: joinId(1) } });
  for (const n of [1, 2]) await api('POST', `/api/sessions/${code}/vote`, { key: voterKey, body: { round: 1, seq: 1, videoId: vid(n), yes: true } });
  const [a, b] = await Promise.all([
    api('POST', `/api/sessions/${code}/close-round`, { key: hostKey, body: { round: 1 } }),
    api('POST', `/api/sessions/${code}/close-round`, { key: hostKey, body: { round: 1 } }),
  ]);
  assert.equal(a.body.phase, 'rating');
  assert.equal(b.body.phase, 'rating');
  assert.equal(a.body.round, b.body.round);
  const future = await api('POST', `/api/sessions/${code}/close-round`, { key: hostKey, body: { round: 9 } });
  assert.equal(future.status, 409);
  assert.equal(future.body.error, 'future_round');
  const [endRes, candRes] = await Promise.all([
    api('POST', `/api/sessions/${code}/end`, { key: hostKey }),
    api('POST', `/api/sessions/${code}/candidates`, { key: hostKey, body: { round: a.body.round, candidates: [] } }),
  ]);
  assert.equal(endRes.status, 200);
  assert.ok([404, 409].includes(candRes.status));
});

test('codes are never signed or accepted without the secret', async () => {
  await assert.rejects(makeCode(undefined), /CODE_KEY/);
  await assert.rejects(verifyCode('', await makeCode('k')), /CODE_KEY/);
});

test('plain HTTP is redirected to HTTPS before anything is served', async () => {
  const { env, calls } = makeEnv();
  for (const path of ['/s/abc', '/api/sessions/abc/state?since=1']) {
    const res = await handle(new Request(`http://vote.ryanhq.me${path}`), env, stubLimiters());
    assert.equal(res.status, 308);
    assert.equal(res.headers.get('Location'), `https://vote.ryanhq.me${path}`);
  }
  assert.equal(calls.get, 0);
  const dev = await handle(new Request('http://vote.ryanhq.me/s/abc'), { ...env, ALLOW_HTTP: '1' }, stubLimiters());
  assert.equal(dev.status, 200);
  assert.match(dev.headers.get('Strict-Transport-Security'), /max-age=/);
});
