// Deploy check for the session-creation limiter: 20 creations as fast as possible must hit at least one 429.
// Usage: node scripts/burst.mjs https://vote.ryanhq.me   Run it before e2e.mjs; it waits 60 s at the end.

const base = (process.argv[2] ?? '').replace(/\/$/, '');
if (!/^https?:\/\//.test(base)) {
  console.error('Usage: node scripts/burst.mjs <base URL>');
  process.exit(2);
}

const body = JSON.stringify({ candidates: [{ id: 'burstCheck1', title: 'Burst check', channel: 'Blend Test', rank: 1 }] });
const results = await Promise.all(Array.from({ length: 20 }, () =>
  fetch(`${base}/api/sessions`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body })
    .then(async r => ({ status: r.status, data: r.status === 200 ? await r.json() : null }))));

const created = results.filter(r => r.status === 200);
const limited = results.filter(r => r.status === 429).length;
for (const { data } of created) {
  await fetch(`${base}/api/sessions/${data.code}/end`, { method: 'POST', headers: { Authorization: `Bearer ${data.hostKey}` } });
}
console.log(`created ${created.length}, limited ${limited}, other ${20 - created.length - limited}; ended ${created.length}`);
console.log('Waiting 60 s for the limiter window to pass...');
await new Promise(r => setTimeout(r, 60_000));
console.log(limited > 0 ? 'ok   at least one 429' : 'FAIL no 429 in 20 creations');
process.exit(limited > 0 ? 0 : 1);
