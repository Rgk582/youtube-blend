// Vote rules (PLAN-CHANGE-1 3.1 and 3.3) as pure functions over a plain state object.
// Every write returns { state } (a new object) or throws VoteError. The clock and random
// source are passed in, so tests are deterministic.

export const SESSION_TTL_MS = 24 * 60 * 60 * 1000;
export const MAX_VOTERS = 30;
export const MAX_SET = 15;

export class VoteError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

const fail = (status, code, message) => { throw new VoteError(status, code, message); };

// Candidates arrive already validated by the Worker; here we check the cross-set rules.
function checkSet(list, usedIds, minRank) {
  const ids = new Set(usedIds);
  const ranks = new Set();
  for (const c of list) {
    if (ids.has(c.id)) fail(400, 'duplicate_id', `Video ${c.id} is already in this vote.`);
    if (ranks.has(c.rank)) fail(400, 'duplicate_rank', `Rank ${c.rank} is used twice.`);
    if (c.rank <= minRank) fail(400, 'rank_order', 'Ranks in a new set must be higher than every earlier rank.');
    ids.add(c.id);
    ranks.add(c.rank);
  }
  return [...list].sort((a, b) => a.rank - b.rank);
}

export function createSession(candidates, { code, hostKey, now }) {
  if (!Array.isArray(candidates) || candidates.length < 1 || candidates.length > MAX_SET) {
    fail(400, 'bad_candidates', 'Send 1 to 15 candidates.');
  }
  const sorted = checkSet(candidates, [], 0);
  return {
    state: {
      code,
      hostKey,
      createdAt: now,
      expiresAt: now + SESSION_TTL_MS,
      version: 1,
      round: 1,
      phase: 'swipe',
      set: 1,
      candidates: sorted,
      usedIds: sorted.map(c => c.id),
      maxRank: sorted[sorted.length - 1].rank,
      finalists: [],
      voters: [],
      result: null,
    },
  };
}

export const isExpired = (state, now) => now >= state.expiresAt;

// Moves to a new phase: every phase change starts a new round with empty ballots.
function advance(s, phase) {
  s.phase = phase;
  s.round += 1;
  for (const v of s.voters) v.ballot = {};
}

const bump = s => { s.version += 1; return { state: s }; };

function checkRound(state, round) {
  if (!Number.isInteger(round)) fail(400, 'bad_round', 'round must be a whole number.');
  if (round > state.round) fail(409, 'future_round', 'That round has not started.');
  return round < state.round; // true means stale: answer with the current view, change nothing
}

function notEnded(state) {
  if (state.phase === 'ended') fail(404, 'ended', 'This vote has ended.');
}

export function findVoter(state, key) {
  return key ? state.voters?.find(v => v.key === key) : undefined;
}

export function join(state, { name, joinId, voterKey }) {
  notEnded(state);
  const existing = state.voters.find(v => v.joinId === joinId);
  // A repeated joinId recovers the same voter, so a lost response can't create a ghost.
  if (existing) return { state, voter: existing };
  if (state.phase === 'result' || state.phase === 'noPick') fail(409, 'closed', 'Voting is over.');
  if (state.voters.length >= MAX_VOTERS) fail(409, 'full', 'Vote full.');
  const s = structuredClone(state);
  const voter = { key: voterKey, joinId, name, ballot: {} };
  s.voters.push(voter);
  return { ...bump(s), voter };
}

// Shared by vote and rate: highest seq wins, equal seq must carry the same value.
function record(state, voterKey, { round, seq, videoId, value }, phase, items) {
  notEnded(state);
  if (checkRound(state, round)) return { state };
  if (state.phase !== phase) fail(409, 'wrong_phase', 'This round has closed.');
  const voter = findVoter(state, voterKey);
  if (!voter) fail(401, 'bad_key', 'Unknown voter key.');
  if (!items.includes(videoId)) fail(400, 'not_in_round', 'That video is not in this round.');
  if (!Number.isInteger(seq) || seq < 1) fail(400, 'bad_seq', 'seq must be a whole number from 1.');
  const prev = voter.ballot[videoId];
  if (prev && seq < prev.seq) return { state };
  if (prev && seq === prev.seq) {
    if (prev.value === value) return { state };
    fail(409, 'seq_conflict', 'A different answer was already saved with this seq.');
  }
  const s = structuredClone(state);
  findVoter(s, voterKey).ballot[videoId] = { value, seq };
  return bump(s);
}

export function vote(state, voterKey, { round, seq, videoId, yes }) {
  if (typeof yes !== 'boolean') fail(400, 'bad_yes', 'yes must be true or false.');
  return record(state, voterKey, { round, seq, videoId, value: yes }, 'swipe', state.candidates?.map(c => c.id) ?? []);
}

export function rate(state, voterKey, { round, seq, videoId, score }) {
  if (!Number.isInteger(score) || score < 1 || score > 10) fail(400, 'bad_score', 'score must be a whole number from 1 to 10.');
  return record(state, voterKey, { round, seq, videoId, value: score }, 'rating', state.finalists ?? []);
}

// Ties among the highest totals: coin for 2, die for 3. Options are in blend rank order.
export function drawTiebreak(tied, randomInt) {
  if (tied.length === 2) {
    const face = randomInt(2) === 0 ? 'heads' : 'tails';
    return { tiebreak: { kind: 'coin', face, options: tied }, winner: tied[face === 'heads' ? 0 : 1] };
  }
  const roll = randomInt(6) + 1;
  return { tiebreak: { kind: 'dice', roll, options: tied }, winner: tied[Math.floor((roll - 1) / 2)] };
}

export function closeRound(state, { round }, randomInt) {
  notEnded(state);
  if (checkRound(state, round)) return { state };
  const s = structuredClone(state);
  if (s.phase === 'swipe') {
    if (!s.voters.some(v => Object.keys(v.ballot).length > 0)) {
      fail(409, 'no_answers', 'Nobody has answered yet.');
    }
    const yes = c => s.voters.filter(v => v.ballot[c.id]?.value === true).length;
    const ranked = s.candidates
      .map(c => ({ id: c.id, rank: c.rank, yes: yes(c) }))
      .filter(c => c.yes > 0)
      .sort((a, b) => b.yes - a.yes || a.rank - b.rank);
    if (ranked.length === 0) {
      advance(s, s.set === 1 ? 'needsCandidates' : 'noPick');
    } else if (ranked.length === 1) {
      s.result = { winner: ranked[0].id, totals: null, tiebreak: null };
      s.finalists = [ranked[0].id];
      advance(s, 'result');
    } else {
      // Finalists are shown in blend order, not by yes count.
      s.finalists = ranked.slice(0, 3).sort((a, b) => a.rank - b.rank).map(c => c.id);
      advance(s, 'rating');
    }
    return bump(s);
  }
  if (s.phase === 'rating') {
    // Everyone joined at close counts, with 5 for each missing rating.
    const totals = s.finalists.map(id => ({ id, total: s.voters.reduce((sum, v) => sum + (v.ballot[id]?.value ?? 5), 0) }));
    const best = Math.max(...totals.map(t => t.total));
    const tied = totals.filter(t => t.total === best).map(t => t.id);
    const { winner, tiebreak } = tied.length === 1 ? { winner: tied[0], tiebreak: null } : drawTiebreak(tied, randomInt);
    s.result = { winner, totals, tiebreak };
    advance(s, 'result');
    return bump(s);
  }
  fail(409, 'wrong_phase', 'There is no open round to close.');
}

export function addCandidates(state, { round, candidates }) {
  notEnded(state);
  if (checkRound(state, round)) return { state };
  if (state.phase !== 'needsCandidates') fail(409, 'wrong_phase', 'Fresh picks are only accepted after a set with no yes.');
  if (!Array.isArray(candidates) || candidates.length > MAX_SET) fail(400, 'bad_candidates', 'Send 0 to 15 candidates.');
  const s = structuredClone(state);
  if (candidates.length === 0) {
    advance(s, 'noPick');
    return bump(s);
  }
  s.candidates = checkSet(candidates, s.usedIds, s.maxRank);
  s.usedIds.push(...s.candidates.map(c => c.id));
  s.maxRank = s.candidates[s.candidates.length - 1].rank;
  s.set = 2;
  advance(s, 'swipe');
  return bump(s);
}

// Ending drops everything but what is needed to answer "ended" until expiry.
export function endSession(state) {
  if (state.phase === 'ended') return { state };
  const { code, hostKey, createdAt, expiresAt, version, round } = state;
  return { state: { code, hostKey, createdAt, expiresAt, version: version + 1, round: round + 1, phase: 'ended' } };
}

const publicCandidate = c => ({ id: c.id, title: c.title, channel: c.channel, thumb: c.thumb ?? null });

function currentItems(state) {
  if (state.phase === 'swipe') return state.candidates.map(c => c.id);
  if (state.phase === 'rating') return state.finalists;
  return [];
}

const isFinished = (state, v) => {
  const items = currentItems(state);
  return items.length > 0 && items.every(id => v.ballot[id]);
};

// Names get a number suffix for repeats, in join order: "Sam", "Sam (2)".
function displayNames(voters) {
  const seen = new Map();
  return voters.map(v => {
    const n = (seen.get(v.name) ?? 0) + 1;
    seen.set(v.name, n);
    return n === 1 ? v.name : `${v.name} (${n})`;
  });
}

// role: 'host' | 'voter' | 'none'. Never includes keys, joinIds or other voters' answers.
export function viewFor(state, role, voterKey) {
  const base = { version: state.version, round: state.round, phase: state.phase, expiresAt: state.expiresAt };
  if (state.phase === 'ended') return base;
  const byId = new Map([...state.candidates].map(c => [c.id, c]));
  const view = { ...base, set: state.set, full: state.voters.length >= MAX_VOTERS };
  if (state.phase === 'swipe') view.candidates = state.candidates.map(publicCandidate);
  if (state.phase === 'rating' || state.phase === 'result') {
    view.finalists = state.finalists.map(id => publicCandidate(byId.get(id)));
  }
  if (state.phase === 'result') {
    view.result = {
      winner: publicCandidate(byId.get(state.result.winner)),
      totals: state.result.totals,
      tiebreak: state.result.tiebreak,
    };
  }
  if (role === 'host') {
    const names = displayNames(state.voters);
    view.voters = state.voters.map((v, i) => ({ name: names[i], finished: isFinished(state, v) }));
    view.counts = {
      joined: state.voters.length,
      finished: view.voters.filter(v => v.finished).length,
      answered: state.voters.filter(v => Object.keys(v.ballot).length > 0).length,
    };
  }
  if (role === 'voter') {
    const me = findVoter(state, voterKey);
    const answers = {};
    for (const [id, a] of Object.entries(me.ballot)) {
      answers[id] = state.phase === 'rating' ? { score: a.value, seq: a.seq } : { yes: a.value, seq: a.seq };
    }
    view.me = { answers, finished: isFinished(state, me) };
  }
  return view;
}
