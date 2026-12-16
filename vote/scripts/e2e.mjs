// Plays whole vote sessions over HTTP with a host and 4 voters.
// Usage: node scripts/e2e.mjs http://localhost:8787   (or https://vote.ryanhq.me)
// Creates 4 sessions, which stays under the limit of 5 per minute per address.

const base = (process.argv[2] ?? '').replace(/\/$/, '');
if (!/^https?:\/\//.test(base)) {
  console.error('Usage: node scripts/e2e.mjs <base URL>');
  process.exit(2);
}

let failures = 0;
const check = (ok, label) => {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}`);
  if (!ok) failures += 1;
};

async function call(method, path, { body, key } = {}) {
  const headers = {};
  if (key) headers.Authorization = `Bearer ${key}`;
  if (body) headers['Content-Type'] = 'application/json';
  const res = await fetch(base + path, { method, headers, body: body && JSON.stringify(body) });
  const text = await res.text();
  return { status: res.status, headers: res.headers, data: text ? JSON.parse(text) : null };
}

const vid = n => `e2eVideo${String(n).padStart(3, '0')}`;
const cands = (count, first = 1) => Array.from({ length: count }, (_, i) => ({
  id: vid(first + i), title: `Test video ${first + i}`, channel: 'Blend Test', thumb: `https://i.ytimg.com/vi/${vid(first + i)}/mqdefault.jpg`, rank: first + i,
}));
const randomId = () => Buffer.from(crypto.getRandomValues(new Uint8Array(16))).toString('base64url');

async function start(count) {
  const res = await call('POST', '/api/sessions', { body: { candidates: cands(count) } });
  if (res.status !== 200) throw new Error(`create answered ${res.status}: ${JSON.stringify(res.data)}`);
  const { code, hostKey } = res.data;
  const s = `/api/sessions/${code}`;
  const host = { state: () => call('GET', `${s}/state`, { key: hostKey }) };
  host.close = async () => call('POST', `${s}/close-round`, { key: hostKey, body: { round: (await host.state()).data.round } });
  host.send = async list => call('POST', `${s}/candidates`, { key: hostKey, body: { round: (await host.state()).data.round, candidates: list } });
  host.end = () => call('POST', `${s}/end`, { key: hostKey });
  const voters = [];
  for (const name of ['Sam', 'Jo', 'Lee', 'Ana']) {
    const j = await call('POST', `${s}/join`, { body: { name, joinId: randomId() } });
    if (j.status !== 200) throw new Error(`join answered ${j.status}`);
    const key = j.data.voterKey;
    voters.push({
      state: () => call('GET', `${s}/state`, { key }),
      vote: (round, videoId, yes, seq = 1) => call('POST', `${s}/vote`, { key, body: { round, seq, videoId, yes } }),
      rate: (round, videoId, score) => call('POST', `${s}/rate`, { key, body: { round, seq: 1, videoId, score } }),
    });
  }
  return { code, s, res, host, voters, hostKey };
}

// yesSets[i] lists the candidate numbers voter i says yes to; all others get a no.
async function swipe(voters, ids, yesSets) {
  for (const [i, v] of voters.entries()) {
    const { round } = (await v.state()).data;
    for (const id of ids) await v.vote(round, id, yesSets[i].includes(id));
  }
}

async function normalRun() {
  console.log('\nNormal run');
  const { code, res, host, voters, s, hostKey } = await start(5);
  check(res.data.url === `https://vote.ryanhq.me/s/${code}` && typeof res.data.expiresAt === 'number', 'create returns url and expiresAt');
  check((await host.state()).data.counts.joined === 4, 'host sees 4 voters');
  // Changed answer: Sam first says yes to 5, then no with a higher seq.
  const r1 = (await voters[0].state()).data.round;
  await voters[0].vote(r1, vid(5), true, 1);
  await swipe(voters, cands(5).map(c => c.id), [[vid(1), vid(2)], [vid(2), vid(3)], [vid(2), vid(4)], [vid(3)]]);
  const changed = await voters[0].vote(r1, vid(5), false, 2);
  check(changed.data.me.answers[vid(5)].yes === false, 'changed answer is kept');
  const h = (await host.state()).data;
  check(h.counts.finished === 4 && h.voters.every(v => v.finished), 'host sees everyone finished');
  const leak = JSON.stringify((await voters[1].state()).data);
  check(!leak.includes('Sam') && !leak.includes(vid(1) + '","yes'), 'voter view hides other voters');
  const closed = await host.close();
  // yes: v2=3, v3=2, then v1 and v4 tie at 1 and v1 wins on blend rank.
  check(closed.data.phase === 'rating' && closed.data.finalists.map(f => f.id).join() === [vid(1), vid(2), vid(3)].join(), 'finalists v1, v2, v3 in blend order');
  const retry = await call('POST', `${s}/close-round`, { key: hostKey, body: { round: closed.data.round - 1 } });
  check(retry.status === 200 && retry.data.phase === 'rating' && retry.data.round === closed.data.round, 'retried close for the old round changes nothing');
  check((await call('POST', `${s}/close-round`, { body: { round: closed.data.round } })).status === 401, 'close without a key is refused');
  const round = closed.data.round;
  const scores = [[3, 9, 6], [4, 8, 7], [5, 10, 2]]; // Ana never rates: 5 each
  for (const [i, sc] of scores.entries()) {
    for (const [j, f] of closed.data.finalists.entries()) await voters[i].rate(round, f.id, sc[j]);
  }
  const result = await host.close();
  const r = result.data.result;
  check(result.data.phase === 'result' && r.winner.id === vid(2), 'winner is v2');
  check(JSON.stringify(r.totals) === JSON.stringify([{ id: vid(1), total: 17 }, { id: vid(2), total: 32 }, { id: vid(3), total: 20 }]), 'totals count missing ratings as 5');
  check(r.tiebreak === null, 'no tie-break');
  check((await voters[3].state()).data.result.winner.id === vid(2), 'voters see the same winner');
  const late = await call('POST', `${s}/join`, { body: { name: 'Late', joinId: randomId() } });
  check(late.status === 409, 'join after the result is refused with 409');
  const keyless = await call('GET', `${s}/state`);
  check(keyless.data.result.winner.id === vid(2), 'keyless read shows the outcome');
  await host.end();
}

async function coinTie() {
  console.log('\nTie with a coin flip');
  const { host, voters } = await start(3);
  await swipe(voters, cands(3).map(c => c.id), [[vid(1)], [vid(2)], [], []]);
  const closed = await host.close();
  check(closed.data.finalists.length === 2, 'exactly 2 finalists');
  for (const v of voters) for (const f of closed.data.finalists) await v.rate(closed.data.round, f.id, 6);
  const result = (await host.close()).data.result;
  const t = result.tiebreak;
  check(t?.kind === 'coin' && ['heads', 'tails'].includes(t.face), `coin flip stored (${t?.face})`);
  check(result.winner.id === t.options[t.face === 'heads' ? 0 : 1], 'winner matches the coin face');
  const seen = await Promise.all(voters.map(v => v.state()));
  check(seen.every(x => JSON.stringify(x.data.result.tiebreak) === JSON.stringify(t)), 'every voter sees the same flip');
  await host.end();
}

async function noYesThenSecondSet() {
  console.log('\nNo yes in the first set, then a second set');
  const { host, voters } = await start(15);
  await swipe(voters, cands(15).map(c => c.id), [[], [], [], []]);
  const closed = await host.close();
  check(closed.data.phase === 'needsCandidates', 'phase needsCandidates');
  const reused = await host.send(cands(2, 15));
  check(reused.status === 400, 'second set reusing an ID is refused');
  const sent = await host.send(cands(14, 16));
  check(sent.data.phase === 'swipe' && sent.data.set === 2 && sent.data.candidates.length === 14, 'second set of 14 starts');
  check(Object.keys((await voters[0].state()).data.me.answers).length === 0, 'answers cleared');
  const stale = await voters[0].vote(closed.data.round - 1, vid(1), true);
  check(stale.status === 200 && Object.keys(stale.data.me.answers).length === 0, 'late answer from set 1 is ignored');
  await swipe(voters, cands(14, 16).map(c => c.id), [[vid(20)], [vid(20)], [], []]);
  const result = await host.close();
  check(result.data.phase === 'result' && result.data.result.winner.id === vid(20) && result.data.result.totals === null, 'single yes wins outright');
  await host.end();
}

async function endVoting() {
  console.log('\nEnd Voting');
  const { host, voters, s } = await start(4);
  const a = await host.end();
  const b = await host.end();
  check(a.status === 200 && b.status === 200 && b.data.phase === 'ended', 'end succeeds and repeats');
  check((await voters[0].state()).data.phase === 'ended', 'voter sees ended');
  check((await call('POST', `${s}/join`, { body: { name: 'X', joinId: randomId() } })).status === 404, 'join after end is 404');
}

async function headersAndCodes() {
  console.log('\nHeaders and codes');
  const page = await fetch(`${base}/s/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA`);
  const html = await page.text();
  const apiRes = await call('GET', '/api/sessions/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/state');
  check(page.status === 200 && html.includes('<title>Blend Voting</title>'), 'page served for /s/<code>');
  for (const [name, r] of [['page', page], ['api', apiRes]]) {
    check(r.headers.get('content-security-policy') === "default-src 'self'; img-src https://i.ytimg.com https://*.ytimg.com; frame-ancestors 'none'; base-uri 'none'", `${name}: CSP`);
    check(r.headers.get('referrer-policy') === 'no-referrer', `${name}: Referrer-Policy`);
    check(r.headers.get('x-content-type-options') === 'nosniff', `${name}: nosniff`);
    check(!r.headers.get('set-cookie'), `${name}: no cookie`);
  }
  check(apiRes.headers.get('cache-control') === 'no-store', 'api: Cache-Control no-store');
  check(apiRes.status === 404, 'unsigned code is 404');
}

try {
  await headersAndCodes();
  await normalRun();
  await coinTie();
  await noYesThenSecondSet();
  await endVoting();
} catch (e) {
  console.log(`FAIL ${e.message}`);
  failures += 1;
}
console.log(failures ? `\n${failures} check(s) failed` : '\nAll checks passed');
process.exit(failures ? 1 : 0);
