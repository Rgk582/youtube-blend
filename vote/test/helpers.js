import { VoteSession, handle } from '../src/worker.js';

export const CODE_KEY = 'test-key-0123456789';
export const T0 = Date.UTC(2026, 11, 16, 12);

// 11-char video IDs that differ by number: v0000000001, v0000000002, ...
export const vid = n => `v${String(n).padStart(10, '0')}`;

export function candidates(count, firstRank = 1) {
  return Array.from({ length: count }, (_, i) => ({
    id: vid(firstRank + i),
    title: `Video ${firstRank + i}`,
    channel: 'Night Sky',
    thumb: `https://i.ytimg.com/vi/${vid(firstRank + i)}/mqdefault.jpg`,
    rank: firstRank + i,
  }));
}

// In-memory stand-in for ctx.storage with the calls VoteSession uses.
export class FakeStorage {
  constructor() { this.data = new Map(); this.alarm = null; this.failDeletes = 0; }
  async get(k) { return structuredClone(this.data.get(k)); }
  async put(k, v) { this.data.set(k, structuredClone(v)); }
  async setAlarm(t) { this.alarm = t; }
  async getAlarm() { return this.alarm; }
  async deleteAll() {
    if (this.failDeletes > 0) { this.failDeletes -= 1; throw new Error('storage unavailable'); }
    this.data.clear();
    this.alarm = null; // compatibility date 2026-02-24 or later
  }
}

// Fixed-window counter keyed by limiter and key; tests advance windows with reset().
export function stubLimiters(limits = { create: 5, keyed: 120, anon: 120 }) {
  const counts = new Map();
  const make = name => async key => {
    const k = `${name}:${key}`;
    const n = (counts.get(k) ?? 0) + 1;
    counts.set(k, n);
    return n <= limits[name];
  };
  return { create: make('create'), keyed: make('keyed'), anon: make('anon'), counts, reset: () => counts.clear() };
}

// A Worker env whose Durable Object namespace runs real VoteSession objects in memory.
export function makeEnv({ now = () => T0, random = () => 0 } = {}) {
  const objects = new Map();
  const calls = { idFromName: 0, get: 0 };
  const env = {
    CODE_KEY,
    ASSETS: { fetch: async req => new Response(`asset ${new URL(req.url).pathname}`, { headers: { 'Content-Type': 'text/html' } }) },
    VOTE_SESSION: {
      idFromName: name => { calls.idFromName += 1; return { name }; },
      get: id => {
        calls.get += 1;
        if (!objects.has(id.name)) {
          const storage = new FakeStorage();
          objects.set(id.name, { storage, object: new VoteSession({ id, storage }, {}, { now: () => env.now(), random: n => env.random(n) }) });
        }
        const entry = objects.get(id.name);
        // Input gates run one request at a time per object, since it only awaits storage.
        return { fetch: (url, init) => (entry.queue = (entry.queue ?? Promise.resolve()).then(() => entry.object.fetch(new Request(url, init)))) };
      },
    },
  };
  env.now = now;
  env.random = random;
  return { env, objects, calls };
}

// Small HTTP client over handle() so tests read like the real API.
export function client(env, limiters = stubLimiters(), ip = '203.0.113.7') {
  return async (method, path, { body, key, raw } = {}) => {
    const headers = { 'CF-Connecting-IP': ip };
    if (key) headers.Authorization = `Bearer ${key}`;
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const res = await handle(new Request(`https://vote.ryanhq.me${path}`, {
      method, headers, body: raw ?? (body === undefined ? undefined : JSON.stringify(body)),
    }), env, limiters);
    const text = await res.text();
    const isJson = res.headers.get('Content-Type')?.includes('json');
    return { status: res.status, headers: res.headers, body: isJson ? JSON.parse(text) : text || null };
  };
}

export const joinId = n => `${String(n).padStart(21, 'j')}A`;
