import { test } from 'node:test';
import assert from 'node:assert/strict';
import { PREFIX, JOIN_TTL_MS, purgeExpired, readEntry, startJoin, finishJoin, dropEntry, shouldApply, seqsFromView, randomId, backoff } from '../public/store.js';
import { KEY_RE } from '../src/codes.js';

// Same surface as window.localStorage.
class MemoryStorage {
  constructor() { this.m = new Map(); }
  get length() { return this.m.size; }
  key(i) { return [...this.m.keys()][i] ?? null; }
  getItem(k) { return this.m.has(k) ? this.m.get(k) : null; }
  setItem(k, v) { this.m.set(k, String(v)); }
  removeItem(k) { this.m.delete(k); }
}

const NOW = 1_800_000_000_000;

test('purge removes expired and unreadable entries and leaves others alone', () => {
  const st = new MemoryStorage();
  st.setItem(PREFIX + 'old', JSON.stringify({ voterKey: 'k', expiresAt: NOW - 1 }));
  st.setItem(PREFIX + 'edge', JSON.stringify({ voterKey: 'k', expiresAt: NOW }));
  st.setItem(PREFIX + 'live', JSON.stringify({ voterKey: 'k', expiresAt: NOW + 1000 }));
  st.setItem(PREFIX + 'junk', '{nope');
  st.setItem('other-app', 'keep');
  purgeExpired(st, NOW);
  assert.deepEqual([...st.m.keys()].sort(), [PREFIX + 'live', 'other-app']);
});

test('a join that never completed is cleaned up once its 24 hours pass', () => {
  const st = new MemoryStorage();
  const e = startJoin(st, 'abc', 'J', NOW);
  assert.equal(e.expiresAt, NOW + JOIN_TTL_MS);
  assert.equal(readEntry(st, 'abc', NOW + JOIN_TTL_MS - 1).joinId, 'J');
  purgeExpired(st, NOW + JOIN_TTL_MS);
  assert.equal(st.length, 0);
});

test('recovery after reload: joinId survives until the voter key is stored, then is dropped', () => {
  const st = new MemoryStorage();
  startJoin(st, 'abc', 'J', NOW);
  // Page reloads before the response arrived: same joinId is read back for the retry.
  assert.equal(readEntry(st, 'abc', NOW + 5).joinId, 'J');
  finishJoin(st, 'abc', 'KEY', NOW + 1000);
  assert.deepEqual(readEntry(st, 'abc', NOW + 5), { voterKey: 'KEY', expiresAt: NOW + 1000 });
});

test('removal on ended or 404, and on "Join with another name", touches only that session', () => {
  const st = new MemoryStorage();
  finishJoin(st, 'a', 'K1', NOW + 1000);
  finishJoin(st, 'b', 'K2', NOW + 1000);
  dropEntry(st, 'a');
  assert.equal(readEntry(st, 'a', NOW), null);
  assert.equal(readEntry(st, 'b', NOW).voterKey, 'K2');
});

test('ordering: a poll that started before an edit and arrives after it is ignored', () => {
  const shown = { identity: 1, version: 7 }; // the edit response
  assert.equal(shouldApply(shown, { identity: 1, version: 6 }), false); // older poll
  assert.equal(shouldApply(shown, { identity: 1, version: 7 }), false);
  assert.equal(shouldApply(shown, { identity: 1, version: 8 }), true);
});

test('ordering: a late swipe response during rating, and any response after "Join with another name"', () => {
  assert.equal(shouldApply({ identity: 1, version: 20 }, { identity: 1, version: 15 }), false);
  // New identity starts from version 0, and responses tagged with the old identity never apply.
  assert.equal(shouldApply({ identity: 2, version: 0 }, { identity: 1, version: 99 }), false);
  assert.equal(shouldApply({ identity: 2, version: 0 }, { identity: 2, version: 21 }), true);
});

test('seq counters are restored from the view and never go back', () => {
  const view = { me: { answers: { a: { yes: true, seq: 4 }, b: { yes: false, seq: 1 } } } };
  assert.deepEqual(seqsFromView(view), { a: 4, b: 1 });
  assert.deepEqual(seqsFromView(view, { a: 6, c: 2 }), { a: 6, b: 1, c: 2 });
  assert.deepEqual(seqsFromView({ phase: 'swipe' }), {});
});

test('joinId is 16 random bytes in the exact base64url the server accepts', () => {
  for (let i = 0; i < 50; i++) assert.match(randomId(), KEY_RE);
});

test('backoff doubles from 2 s and caps at 30 s', () => {
  assert.deepEqual([0, 1, 2, 3, 4, 10].map(backoff), [2000, 4000, 8000, 16000, 30000, 30000]);
});
