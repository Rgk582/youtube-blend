import { test } from 'node:test';
import assert from 'node:assert/strict';
import * as L from '../src/logic.js';
import { candidates, vid, T0, joinId } from './helpers.js';

const fixed = values => { const q = [...values]; return () => q.shift(); };

function session(n = 5) {
  return L.createSession(candidates(n), { code: 'c', hostKey: 'HOST', now: T0 }).state;
}

// Adds voters V1..Vn with keys K1..Kn.
function withVoters(state, n) {
  for (let i = 1; i <= n; i++) state = L.join(state, { name: `V${i}`, joinId: joinId(i), voterKey: `K${i}` }).state;
  return state;
}

// answers: { K1: [yes ids], ... }; everything else in the set gets a No.
function swipe(state, answers) {
  for (const [key, yesIds] of Object.entries(answers)) {
    for (const c of state.candidates) {
      state = L.vote(state, key, { round: state.round, seq: 1, videoId: c.id, yes: yesIds.includes(c.id) }).state;
    }
  }
  return state;
}

const close = (state, random = () => 0) => L.closeRound(state, { round: state.round }, random).state;

const assertErr = (fn, status, code) => assert.throws(fn, e => e instanceof L.VoteError && e.status === status && e.code === code);

test('snapshot lengths 1, 12, 15, 16 and 29 give the right sets', () => {
  for (const total of [1, 12, 15, 16, 29]) {
    const snapshot = candidates(total);
    let s = L.createSession(snapshot.slice(0, 15), { code: 'c', hostKey: 'H', now: T0 }).state;
    assert.equal(s.candidates.length, Math.min(total, 15));
    s = withVoters(s, 1);
    s = close(swipe(s, { K1: [] }));
    assert.equal(s.phase, 'needsCandidates');
    const rest = snapshot.slice(15, 30);
    s = L.addCandidates(s, { round: s.round, candidates: rest }).state;
    if (rest.length === 0) {
      assert.equal(s.phase, 'noPick');
    } else {
      assert.equal(s.phase, 'swipe');
      assert.equal(s.set, 2);
      assert.deepEqual(s.candidates.map(c => c.id), rest.map(c => c.id));
    }
  }
});

test('empty or oversized first set is rejected', () => {
  assertErr(() => L.createSession([], { code: 'c', hostKey: 'H', now: T0 }), 400, 'bad_candidates');
  assertErr(() => L.createSession(candidates(16), { code: 'c', hostKey: 'H', now: T0 }), 400, 'bad_candidates');
});

test('duplicate IDs and ranks are rejected, within and across sets', () => {
  const dupId = candidates(3); dupId[2].id = dupId[0].id;
  assertErr(() => L.createSession(dupId, { code: 'c', hostKey: 'H', now: T0 }), 400, 'duplicate_id');
  const dupRank = candidates(3); dupRank[2].rank = 1;
  assertErr(() => L.createSession(dupRank, { code: 'c', hostKey: 'H', now: T0 }), 400, 'duplicate_rank');

  let s = close(swipe(withVoters(session(3), 1), { K1: [] }));
  const reused = candidates(2, 4); reused[1].id = vid(1);
  assertErr(() => L.addCandidates(s, { round: s.round, candidates: reused }), 400, 'duplicate_id');
  const lowRank = candidates(2, 4).map((c, i) => ({ ...c, rank: 3 + i }));
  assertErr(() => L.addCandidates(s, { round: s.round, candidates: lowRank }), 400, 'rank_order');
});

test('swipe result: 3 or more with a yes gives top 3, tie for third by blend rank', () => {
  let s = withVoters(session(5), 3);
  // yes counts: v1:1, v2:3, v3:1, v4:2, v5:1 -> v2, v4, then v1 wins the tie for third on rank
  s = close(swipe(s, { K1: [vid(1), vid(2), vid(4)], K2: [vid(2), vid(3), vid(4)], K3: [vid(2), vid(5)] }));
  assert.equal(s.phase, 'rating');
  assert.deepEqual(s.finalists, [vid(1), vid(2), vid(4)]); // shown in blend order
});

test('exactly 2 with a yes are both finalists; exactly 1 wins outright', () => {
  let two = close(swipe(withVoters(session(5), 2), { K1: [vid(3)], K2: [vid(5)] }));
  assert.equal(two.phase, 'rating');
  assert.deepEqual(two.finalists, [vid(3), vid(5)]);

  let one = close(swipe(withVoters(session(5), 2), { K1: [vid(4)], K2: [vid(4)] }));
  assert.equal(one.phase, 'result');
  assert.equal(one.result.winner, vid(4));
  assert.equal(one.result.totals, null);
  assert.equal(L.viewFor(one, 'none').result.winner.id, vid(4));
});

test('no yes, fresh set, then no yes again gives noPick', () => {
  let s = close(swipe(withVoters(session(3), 2), { K1: [], K2: [] }));
  assert.equal(s.phase, 'needsCandidates');
  s = L.addCandidates(s, { round: s.round, candidates: candidates(4, 4) }).state;
  assert.equal(s.phase, 'swipe');
  assert.deepEqual(s.voters.map(v => v.ballot), [{}, {}]); // answers cleared, voters kept
  s = close(swipe(s, { K1: [], K2: [] }));
  assert.equal(s.phase, 'noPick');
});

test('empty second set gives noPick', () => {
  let s = close(swipe(withVoters(session(3), 1), { K1: [] }));
  s = L.addCandidates(s, { round: s.round, candidates: [] }).state;
  assert.equal(s.phase, 'noPick');
});

test('closing a swipe round with no answers is refused, even with voters', () => {
  assertErr(() => close(session(3)), 409, 'no_answers');
  assertErr(() => close(withVoters(session(3), 2)), 409, 'no_answers');
  // Any saved answer qualifies, including a single No.
  let s = withVoters(session(3), 1);
  s = L.vote(s, 'K1', { round: 1, seq: 1, videoId: vid(1), yes: false }).state;
  assert.equal(close(s).phase, 'needsCandidates');
});

test('stale, duplicate and future closes', () => {
  let s = withVoters(session(3), 1);
  s = swipe(s, { K1: [vid(1), vid(2)] });
  const after = L.closeRound(s, { round: 1 }, () => 0).state;
  assert.equal(after.phase, 'rating');
  // A retried close for round 1 after a lost response changes nothing.
  const retry = L.closeRound(after, { round: 1 }, () => 0);
  assert.equal(retry.state, after);
  assert.equal(retry.state.phase, 'rating');
  assertErr(() => L.closeRound(after, { round: 5 }, () => 0), 409, 'future_round');
});

test('end races: end after close, close after end, candidates after end', () => {
  let s = swipe(withVoters(session(3), 1), { K1: [] });
  const closed = close(s);
  const ended = L.endSession(closed).state;
  assert.equal(ended.phase, 'ended');
  assert.equal(L.endSession(ended).state, ended); // idempotent
  assertErr(() => L.closeRound(ended, { round: 1 }, () => 0), 404, 'ended');
  assertErr(() => L.addCandidates(ended, { round: closed.round, candidates: candidates(2, 4) }), 404, 'ended');
  const endedFirst = L.endSession(s).state;
  assertErr(() => L.closeRound(endedFirst, { round: s.round }, () => 0), 404, 'ended');
  assert.equal(ended.voters, undefined); // nothing personal kept after end
});

test('ballots outside the round: wrong video, late answer from an earlier round, future round', () => {
  let s = withVoters(session(3), 2);
  assertErr(() => L.vote(s, 'K1', { round: 1, seq: 1, videoId: vid(9), yes: true }), 400, 'not_in_round');
  s = close(swipe(s, { K1: [vid(1), vid(2)], K2: [] }));
  const late = L.vote(s, 'K2', { round: 1, seq: 2, videoId: vid(1), yes: true });
  assert.equal(late.state, s); // ignored, nothing changes
  assertErr(() => L.vote(s, 'K2', { round: s.round, seq: 1, videoId: vid(1), yes: true }), 409, 'wrong_phase');
  assertErr(() => L.rate(s, 'K2', { round: s.round + 1, seq: 1, videoId: vid(1), score: 3 }), 409, 'future_round');
});

test('seq: reverse delivery, retry, conflict and restore from the view', () => {
  let s = withVoters(session(3), 1);
  const v = (seq, yes) => L.vote(s, 'K1', { round: 1, seq, videoId: vid(1), yes });
  s = v(3, true).state;
  assert.equal(v(2, false).state, s); // older change arriving late is ignored
  assert.equal(v(3, true).state, s); // retry of an acknowledged edit
  assertErr(() => v(3, false), 409, 'seq_conflict');
  s = v(4, false).state; // answer changed before close
  assert.deepEqual(L.viewFor(s, 'voter', 'K1').me.answers[vid(1)], { yes: false, seq: 4 });
});

test('ratings in reverse order, then swipe to rating resets counters', () => {
  let s = close(swipe(withVoters(session(3), 1), { K1: [vid(1), vid(2)] }));
  assert.deepEqual(L.viewFor(s, 'voter', 'K1').me.answers, {});
  const r = (seq, score) => L.rate(s, 'K1', { round: s.round, seq, videoId: vid(1), score });
  s = r(2, 9).state;
  assert.equal(r(1, 4).state, s);
  assert.deepEqual(L.viewFor(s, 'voter', 'K1').me.answers[vid(1)], { score: 9, seq: 2 });
  for (const bad of [0, 11, 5.5, '7']) assertErr(() => r(3, bad), 400, 'bad_score');
});

test('rating: missing counts 5, late joiner counted, highest total wins', () => {
  let s = withVoters(session(3), 2);
  s = close(swipe(s, { K1: [vid(1), vid(2), vid(3)], K2: [] }));
  s = L.join(s, { name: 'Late', joinId: joinId(9), voterKey: 'K9' }).state;
  const rate = (key, id, score) => { s = L.rate(s, key, { round: s.round, seq: 1, videoId: id, score }).state; };
  rate('K1', vid(1), 10); rate('K1', vid(2), 1); rate('K1', vid(3), 4);
  rate('K9', vid(3), 7);
  // K2 never rated: 5 each. Totals v1: 10+5+5, v2: 1+5+5, v3: 4+5+7
  s = close(s);
  assert.equal(s.phase, 'result');
  assert.deepEqual(s.result.totals, [{ id: vid(1), total: 20 }, { id: vid(2), total: 11 }, { id: vid(3), total: 16 }]);
  assert.equal(s.result.winner, vid(1));
  assert.equal(s.result.tiebreak, null);
  // Nothing is accepted after close.
  assertErr(() => L.rate(s, 'K1', { round: s.round, seq: 2, videoId: vid(1), score: 1 }), 409, 'wrong_phase');
  assertErr(() => L.join(s, { name: 'X', joinId: joinId(10), voterKey: 'K10' }), 409, 'closed');
});

test('2-way tie: coin flip, heads for the better blend rank', () => {
  const run = draw => {
    let s = close(swipe(withVoters(session(3), 1), { K1: [vid(2), vid(3)] }));
    return close(s, fixed([draw]));
  };
  const heads = run(0);
  assert.deepEqual(heads.result.tiebreak, { kind: 'coin', face: 'heads', options: [vid(2), vid(3)] });
  assert.equal(heads.result.winner, vid(2));
  const tails = run(1);
  assert.equal(tails.result.tiebreak.face, 'tails');
  assert.equal(tails.result.winner, vid(3));
});

test('3-way tie: dice roll maps 1-2, 3-4, 5-6 to blend order', () => {
  for (let r = 0; r < 6; r++) {
    let s = close(swipe(withVoters(session(3), 1), { K1: [vid(1), vid(2), vid(3)] }));
    s = close(s, fixed([r]));
    assert.equal(s.result.tiebreak.kind, 'dice');
    assert.equal(s.result.tiebreak.roll, r + 1);
    assert.equal(s.result.winner, vid(1 + Math.floor(r / 2)));
  }
});

test('join: 30-voter cap, retried joinId returns the same voter', () => {
  let s = withVoters(session(3), 30);
  assertErr(() => L.join(s, { name: 'X', joinId: joinId(31), voterKey: 'K31' }), 409, 'full');
  assert.equal(L.viewFor(s, 'none').full, true);
  const again = L.join(s, { name: 'V1', joinId: joinId(1), voterKey: 'new' });
  assert.equal(again.voter.key, 'K1');
  assert.equal(again.state.voters.length, 30);
  assert.equal(again.state, s);
  assertErr(() => L.join(L.endSession(s).state, { name: 'X', joinId: joinId(40), voterKey: 'K40' }), 404, 'ended');
});

test('version increases on every change and only then', () => {
  let s = session(3);
  const v0 = s.version;
  s = withVoters(s, 1);
  assert.equal(s.version, v0 + 1);
  const same = L.vote(L.vote(s, 'K1', { round: 1, seq: 1, videoId: vid(1), yes: true }).state, 'K1', { round: 1, seq: 1, videoId: vid(1), yes: true }).state;
  assert.equal(same.version, v0 + 2);
});

test('expiry is 24 hours after creation', () => {
  const s = session(1);
  assert.equal(L.isExpired(s, T0 + L.SESSION_TTL_MS - 1), false);
  assert.equal(L.isExpired(s, T0 + L.SESSION_TTL_MS), true);
});

test('views: voters see only their own answers and no keys; host sees names and finished flags', () => {
  let s = withVoters(session(2), 2);
  s = L.join(s, { name: 'V1', joinId: joinId(3), voterKey: 'K3' }).state;
  s = swipe(s, { K1: [vid(1)] });
  s = L.vote(s, 'K2', { round: 1, seq: 1, videoId: vid(2), yes: true }).state;

  const voter = L.viewFor(s, 'voter', 'K2');
  const text = JSON.stringify(voter);
  for (const secret of ['K1', 'K3', 'HOST', joinId(1), 'V1', 'V2']) assert.ok(!text.includes(`"${secret}`), secret);
  assert.deepEqual(Object.keys(voter.me.answers), [vid(2)]);
  assert.equal(voter.voters, undefined);
  assert.equal(voter.candidates[0].rank, undefined);

  const host = L.viewFor(s, 'host');
  assert.deepEqual(host.voters, [{ name: 'V1', finished: true }, { name: 'V2', finished: false }, { name: 'V1 (2)', finished: false }]);
  assert.deepEqual(host.counts, { joined: 3, finished: 1, answered: 2 });
  assert.ok(!JSON.stringify(host).includes('"K1"') && !JSON.stringify(host).includes('HOST'));

  const keyless = L.viewFor(s, 'none');
  assert.equal(keyless.me, undefined);
  assert.equal(keyless.voters, undefined);
  // Totals only appear in result.
  assert.equal(host.result, undefined);
});
