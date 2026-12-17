import { rooms, runRoom } from './rooms.js';
import { cleanDiscovery, generate, reserve } from './discovery.js';
import * as L from './logic.js';
import { makeCode, verifyCode, randomBase64url, randomInt, KEY_RE } from './codes.js';

const MAX_BODY = 16 * 1024;
const HOUR_MS = 60 * 60 * 1000;
const VIDEO_ID_RE = /^[A-Za-z0-9_-]{11}$/;
// The vote link is always the public domain, even under wrangler dev.
const PUBLIC_ORIGIN = 'https://vote.ryanhq.me';

export const SECURITY_HEADERS = {
  'Content-Security-Policy': "default-src 'self'; img-src https://i.ytimg.com https://*.ytimg.com; frame-ancestors 'none'; base-uri 'none'",
  'Referrer-Policy': 'no-referrer',
  'X-Content-Type-Options': 'nosniff',
  'Strict-Transport-Security': 'max-age=31536000',
};

const json = (status, body) => new Response(body === undefined ? null : JSON.stringify(body), {
  status,
  headers: body === undefined ? {} : { 'Content-Type': 'application/json; charset=utf-8' },
});

const error = (status, code, message) => json(status, { error: code, message });

// The three limiters of PLAN-CHANGE-1 3.3. Each takes a key and resolves to true when allowed.
export const bindingLimiters = env => ({
  create: key => env.CREATE_LIMITER.limit({ key }).then(r => r.success),
  keyed: key => env.KEYED_LIMITER.limit({ key }).then(r => r.success),
  anon: key => env.ANON_LIMITER.limit({ key }).then(r => r.success),
});

class BadRequest extends Error {}
const bad = message => { throw new BadRequest(message); };

// Only https thumbnails on i.ytimg.com or another ytimg.com subdomain are kept; others are dropped.
export function cleanThumb(value) {
  if (typeof value !== 'string' || value.length > 500) return null;
  try {
    const u = new URL(value);
    return u.protocol === 'https:' && !u.port && !u.username && u.hostname.endsWith('.ytimg.com') ? u.href : null;
  } catch {
    return null;
  }
}

const textField = (v, field) => {
  if (typeof v !== 'string' || v.length < 1 || v.length > 200) bad(`${field} must be 1 to 200 characters.`);
  return v;
};

export function cleanCandidates(list, min) {
  if (!Array.isArray(list) || list.length < min || list.length > L.MAX_SET) bad(`Send ${min} to 15 candidates.`);
  return list.map(c => {
    if (!c || typeof c !== 'object') bad('Each candidate must be an object.');
    if (typeof c.id !== 'string' || !VIDEO_ID_RE.test(c.id)) bad('Bad video ID.');
    if (!Number.isInteger(c.rank) || c.rank < 1) bad('rank must be a whole number from 1.');
    return { id: c.id, title: textField(c.title, 'title'), channel: textField(c.channel, 'channel'), thumb: cleanThumb(c.thumb), rank: c.rank };
  });
}

// Trimmed, control characters removed, 1 to 24 characters.
export function cleanName(value) {
  if (typeof value !== 'string') bad('Enter a name with 1 to 24 characters.');
  const name = value.replace(/\p{Cc}/gu, '').trim();
  const len = [...name].length;
  if (len < 1 || len > 24) bad('Enter a name with 1 to 24 characters.');
  return name;
}

async function readBody(request) {
  const declared = Number(request.headers.get('Content-Length'));
  if (declared > MAX_BODY) return { tooLarge: true };
  const buf = await request.arrayBuffer();
  if (buf.byteLength > MAX_BODY) return { tooLarge: true };
  if (buf.byteLength === 0) return { body: {} };
  try {
    const body = JSON.parse(new TextDecoder().decode(buf));
    return body && typeof body === 'object' && !Array.isArray(body) ? { body } : { invalid: true };
  } catch {
    return { invalid: true };
  }
}

// Per route: allowed method and the arguments the Durable Object receives.
const ROUTES = {
  state: { method: 'GET' },
  join: { method: 'POST', args: b => {
    if (typeof b.joinId !== 'string' || !KEY_RE.test(b.joinId)) bad('Bad joinId.');
    return { name: cleanName(b.name), joinId: b.joinId };
  } },
  vote: { method: 'POST', args: b => ({ round: b.round, seq: b.seq, videoId: b.videoId, yes: b.yes }) },
  rate: { method: 'POST', args: b => ({ round: b.round, seq: b.seq, videoId: b.videoId, score: b.score }) },
  'close-round': { method: 'POST', args: b => ({ round: b.round }) },
  candidates: { method: 'POST', args: b => ({ round: b.round, candidates: cleanCandidates(b.candidates, 0) }) },
  end: { method: 'POST', args: () => ({}) },
};

const callObject = (env, code, payload) =>
  env.VOTE_SESSION.get(env.VOTE_SESSION.idFromName(code)).fetch('https://session/', { method: 'POST', body: JSON.stringify(payload) });

async function api(request, url, env, limiters) {
  const ip = request.headers.get('CF-Connecting-IP') ?? 'unknown';
  const parts = url.pathname.split('/').filter(Boolean); // ['api', 'sessions', code?, action?]
  if (parts[1] !== 'sessions' || parts.length > 4) return error(404, 'not_found', 'Not found.');

  if (parts.length === 2) {
    if (request.method !== 'POST') return error(405, 'method', 'Use POST.');
    if (!(await limiters.create(ip))) return error(429, 'rate_limited', 'Too many requests.');
    const { body, tooLarge, invalid } = await readBody(request);
    if (tooLarge) return error(413, 'too_large', 'Request body is over 16 KB.');
    if (invalid) return error(400, 'bad_json', 'Body must be a JSON object.');
    let candidates;
    try { candidates = cleanCandidates(body.candidates, 1); } catch (e) { if (e instanceof BadRequest) return error(400, 'bad_request', e.message); throw e; }
    const code = await makeCode(env.CODE_KEY);
    return callObject(env, code, { op: 'create', args: { candidates, code } });
  }

  const [, , code, action] = parts;
  const route = ROUTES[action];
  // Unsigned or malformed codes stop here, before any Durable Object is addressed.
  if (!route || !(await verifyCode(env.CODE_KEY, code))) return error(404, 'not_found', 'This vote has ended.');
  if (request.method !== route.method) return error(405, 'method', `Use ${route.method}.`);

  const auth = request.headers.get('Authorization');
  const key = auth?.startsWith('Bearer ') ? auth.slice(7) : null;
  const keyed = key !== null && KEY_RE.test(key);
  if (!(await (keyed ? limiters.keyed(key) : limiters.anon(ip)))) return error(429, 'rate_limited', 'Too many requests.');
  if (auth !== null && !keyed) return error(401, 'bad_key', 'Unknown key.');

  let args = {};
  if (route.method === 'GET') {
    const since = url.searchParams.get('since');
    if (since !== null) args.since = Number(since);
  } else {
    const { body, tooLarge, invalid } = await readBody(request);
    if (tooLarge) return error(413, 'too_large', 'Request body is over 16 KB.');
    if (invalid) return error(400, 'bad_json', 'Body must be a JSON object.');
    try { args = route.args(body); } catch (e) { if (e instanceof BadRequest) return error(400, 'bad_request', e.message); throw e; }
  }
  const res = await callObject(env, code, { op: action, key, args });
  // A key that turns out to be unknown counts against the keyless limit for this address.
  if (res.status === 401 && keyed && !(await limiters.anon(ip))) return error(429, 'rate_limited', 'Too many requests.');
  return res;
}

async function discovery(request, env, limiters) {
  if (request.method !== 'POST') return json(405);
  if (!env.DISCOVERY_ACCESS || !env.GEMINI_API_KEY) return json(503);
  if (!await limiters.create('discovery:' + request.headers.get('CF-Connecting-IP'))) return json(429);
  const auth = request.headers.get('Authorization');
  if (auth !== 'Bearer ' + env.DISCOVERY_ACCESS) return json(401);
  const { body } = await readBody(request);
  const data = body && cleanDiscovery(body);
  if (!data || JSON.stringify(data).length > 5000) return json(400);
  try {
    const permit = await env.VOTE_SESSION.get(env.VOTE_SESSION.idFromName('discovery-budget-v1'))
      .fetch('https://session/', { method: 'POST', body: JSON.stringify({ op: 'reserveDiscovery' }) });
    if (!permit.ok) return json(429);
    return json(200, await generate(data, env.GEMINI_API_KEY));
  } catch { return json(503); }
}

export async function handle(request, env, limiters = bindingLimiters(env)) {
  const url = new URL(request.url);
  // Cloudflare also answers on port 80. ALLOW_HTTP is set only in .dev.vars, for wrangler dev.
  if (url.protocol === 'http:' && !env.ALLOW_HTTP) {
    url.protocol = 'https:';
    return new Response(null, { status: 308, headers: { Location: url.href } });
  }
  const isApi = url.pathname === '/api' || url.pathname.startsWith('/api/');
  let res;
  const joinPage = /^\/invite\/[\w-]{32}$/.test(url.pathname);
  if (joinPage) {
    res = await env.ASSETS.fetch(new Request(new URL('/invite', url)));
  } else if (url.pathname === '/api/invite-config') {
    res = json(200, { client: env.GOOGLE_WEB_CLIENT_ID || null });
  } else if (url.pathname === '/api/rooms' || url.pathname.startsWith('/api/rooms/')) {
    res = await rooms(request, url, env, limiters, readBody);
  } else if (url.pathname === '/api/discovery') {
    res = await discovery(request, env, limiters);
  } else if (isApi) {
    res = await api(request, url, env, limiters);
  } else if (/^\/s\/[^/]+$/.test(url.pathname)) {
    // Every vote link gets the same page; the page reads the code from its own address.
    res = await env.ASSETS.fetch(new Request(new URL('/', url), { method: request.method }));
  } else {
    res = await env.ASSETS.fetch(request);
  }
  const out = new Response(res.body, res);
  for (const [k, v] of Object.entries(SECURITY_HEADERS)) out.headers.set(k, v);
  if (joinPage || url.pathname === '/invite') {
    out.headers.set('Content-Security-Policy', "default-src 'self'; script-src 'self' https://accounts.google.com/gsi/client; frame-src https://accounts.google.com/gsi/; connect-src 'self' https://accounts.google.com/gsi/ https://www.googleapis.com; style-src 'self' https://accounts.google.com/gsi/style; frame-ancestors 'none'; base-uri 'none'");
    out.headers.set('Cross-Origin-Opener-Policy', 'same-origin-allow-popups');
  }
  if (isApi) out.headers.set('Cache-Control', 'no-store');
  return out;
}

export default { fetch: (request, env) => handle(request, env) };

// One object per session. It checks expiry, loads state, applies one logic.js function and saves.
export class VoteSession {
  constructor(ctx, env, { now = Date.now, random = randomInt } = {}) {
    this.ctx = ctx;
    this.now = now;
    this.random = random;
  }

  async fetch(request) {
    const { op, key, args } = await request.json();
    try {
      if (op === 'room') return runRoom(this.ctx.storage, this.now(), key, args);
      if (op === 'reserveDiscovery') return json(reserve(this.ctx.storage, this.now()) ? 204 : 429);
      const out = await this.run(op, key, args);
      return out === null ? json(204) : json(200, out);
    } catch (e) {
      if (e instanceof L.VoteError) return error(e.status, e.code, e.message);
      throw e;
    }
  }

  async run(op, key, args) {
    const storage = this.ctx.storage;
    const now = this.now();
    if (op === 'create') {
      const { code } = args;
      const { state } = L.createSession(args.candidates, { code, hostKey: randomBase64url(), now });
      await storage.put('state', state);
      await storage.setAlarm(state.expiresAt);
      return { code, hostKey: state.hostKey, url: `${PUBLIC_ORIGIN}/s/${code}`, expiresAt: state.expiresAt };
    }

    const state = await storage.get('state');
    if (!state) throw new L.VoteError(404, 'not_found', 'This vote has ended.');
    if (L.isExpired(state, now)) {
      await this.deleteAll();
      throw new L.VoteError(404, 'not_found', 'This vote has ended.');
    }

    // An ended session keeps no voters, so any key may read that it ended and the host may repeat end.
    if (state.phase === 'ended') {
      if (op === 'state') return args.since === state.version ? null : L.viewFor(state, 'none');
      if (op === 'end' && key === state.hostKey) return L.viewFor(state, 'host');
      throw new L.VoteError(404, 'ended', 'This vote has ended.');
    }

    const role = key == null ? 'none' : key === state.hostKey ? 'host' : L.findVoter(state, key) ? 'voter' : null;
    if (role === null) throw new L.VoteError(401, 'bad_key', 'Unknown key.');
    const need = r => { if (role !== r) throw new L.VoteError(401, 'bad_key', `This needs a ${r} key.`); };

    let next;
    switch (op) {
      case 'state':
        if (args.since === state.version) return null;
        return L.viewFor(state, role, key);
      case 'join': {
        const result = L.join(state, { ...args, voterKey: randomBase64url() });
        await this.save(state, result.state);
        const view = L.viewFor(result.state, 'voter', result.voter.key);
        return { voterKey: result.voter.key, expiresAt: state.expiresAt, view };
      }
      case 'vote': need('voter'); next = L.vote(state, key, args).state; break;
      case 'rate': need('voter'); next = L.rate(state, key, args).state; break;
      case 'close-round': need('host'); next = L.closeRound(state, args, this.random).state; break;
      case 'candidates': need('host'); next = L.addCandidates(state, args).state; break;
      case 'end': need('host'); next = L.endSession(state).state; break;
      default: throw new L.VoteError(404, 'not_found', 'Not found.');
    }
    await this.save(state, next);
    return L.viewFor(next, role, key);
  }

  async save(before, after) {
    if (after !== before) await this.ctx.storage.put('state', after);
  }

  async deleteAll() {
    try {
      await this.ctx.storage.deleteAll();
    } catch {
      // Keep trying hourly; the request still answers 404 because expiry is checked first.
      await this.ctx.storage.setAlarm(this.now() + HOUR_MS);
    }
  }

  async alarm() {
    try {
      await this.ctx.storage.deleteAll();
    } catch (e) {
      await this.ctx.storage.setAlarm(this.now() + HOUR_MS);
      throw e;
    }
  }
}
