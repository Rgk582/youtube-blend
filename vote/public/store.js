// Pure helpers for the voter page, kept free of the DOM so node --test can import them.
// Each session has one localStorage entry: { joinId?, voterKey?, expiresAt }.

export const PREFIX = 'blend-vote:';
export const JOIN_TTL_MS = 24 * 60 * 60 * 1000;

const keyFor = code => PREFIX + code;

function parse(raw) {
  try {
    const e = JSON.parse(raw);
    return e && typeof e === 'object' && Number.isFinite(e.expiresAt) ? e : null;
  } catch {
    return null;
  }
}

// Removes every entry past its expiresAt, and any entry we can't read.
export function purgeExpired(storage, now) {
  const names = [];
  for (let i = 0; i < storage.length; i++) names.push(storage.key(i));
  for (const name of names) {
    if (!name?.startsWith(PREFIX)) continue;
    const e = parse(storage.getItem(name));
    if (!e || e.expiresAt <= now) storage.removeItem(name);
  }
}

export function readEntry(storage, code, now) {
  const e = parse(storage.getItem(keyFor(code)));
  if (!e || e.expiresAt <= now) return null;
  return e;
}

// Stored before the join request is sent, so a lost response can be retried with the same joinId.
export function startJoin(storage, code, joinId, now) {
  const entry = { joinId, expiresAt: now + JOIN_TTL_MS };
  storage.setItem(keyFor(code), JSON.stringify(entry));
  return entry;
}

// The joinId is dropped only once the voter key is safely stored.
export function finishJoin(storage, code, voterKey, expiresAt) {
  const entry = { voterKey, expiresAt };
  storage.setItem(keyFor(code), JSON.stringify(entry));
  return entry;
}

// Used for "Join with another name" and when the session answers ended or 404.
export function dropEntry(storage, code) {
  storage.removeItem(keyFor(code));
}

// A response is shown only if it belongs to the current identity and is newer than what is shown.
export function shouldApply(shown, response) {
  return response.identity === shown.identity && response.version > shown.version;
}

// Highest accepted seq per video in this round, so a reload never restarts at 1.
export function seqsFromView(view, local = {}) {
  const out = { ...local };
  for (const [id, a] of Object.entries(view?.me?.answers ?? {})) out[id] = Math.max(out[id] ?? 0, a.seq);
  return out;
}

export function randomId(cryptoObj = globalThis.crypto) {
  const bytes = cryptoObj.getRandomValues(new Uint8Array(16));
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

// Retry delay after a 429: 2 s doubling to at most 30 s.
export const backoff = attempt => Math.min(30000, 2000 * 2 ** attempt);
