import { makeCode, verifyCode, randomBase64url, KEY_RE } from './codes.js';

const reply = (status, data = {}) => Response.json(data, { status });
const lifetime = 4 * 60 * 60 * 1000;

export async function rooms(request, url, env, limits, readBody) {
  if (!env.CODE_KEY) return reply(503);
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  if (request.method !== 'POST') return reply(405);
  const [, , , room, action, ...extra] = url.pathname.split('/');
  if (extra.length) return reply(404);
  const key = request.headers.get('Authorization')?.match(/^Bearer ([\w-]{22})$/)?.[1];
  const create = url.pathname === '/api/rooms';
  if (!await (create ? limits.create('room:'+ip) : key ? limits.keyed('room:'+key) : limits.anon('room:'+ip))) return reply(429);
  if (!create && !await verifyCode(env.CODE_KEY + ':room', room)) return reply(404);
  const { body } = await readBody(request);
  if (!body || (!create && (!KEY_RE.test(key || '') || !['sync','join','wait','leave','end','remove'].includes(action)))) return reply(400);
  if (action === 'join') {
    if (typeof body.box !== 'string' || body.box.length > 8192 || body.box.length < 128) return reply(400);
    try { if (btoa(atob(body.box)) !== body.box) return reply(400); }
    catch { return reply(400); }
  }
  if (action === 'sync' && body.vote && !await verifyCode(env.CODE_KEY, body.vote)) return reply(400);
  const code = create ? await makeCode(env.CODE_KEY + ':room') : room;
  return env.VOTE_SESSION.get(env.VOTE_SESSION.idFromName('room:'+code)).fetch('https://session/', {
    method: 'POST', body: JSON.stringify({ op: 'room', key, args: { action: create ? 'create' : action, code, body } })
  });
}

export async function runRoom(storage, now, key, { action, code, body }) {
  if (action === 'create') {
    const host = randomBase64url(), expiresAt = now + lifetime;
    await storage.setAlarm(expiresAt);
    await storage.put('room', { host, expiresAt, guests: [], vote: null });
    return reply(200, { code, host, expiresAt });
  }
  const room = await storage.get('room');
  if (!room || now >= room.expiresAt) return reply(404);
  const guest = room.guests.find(g => g.key === key);
  switch (action) {
    case 'join':
      if (guest) return reply(200);
      if (room.vote || room.guests.length >= 12) return reply(409);
      room.guests.push({ id: crypto.randomUUID(), key, box: body.box });
      break;
    case 'wait':
      return guest ? reply(200, { vote: room.vote }) : reply(404);
    case 'leave':
      if (!guest) return reply(404);
      room.guests = room.guests.filter(g => g !== guest);
      break;
    default:
      if (room.host !== key) return reply(403);
      if (action === 'end') {
        await storage.deleteAll();
        return reply(200);
      }
      if (action === 'remove') room.guests = room.guests.filter(g => g.id !== body.id);
      if (action === 'sync') {
        const vote = body.vote || null;
        if (vote !== room.vote) room.vote = vote;
        else return roster(room);
      }
  }
  await storage.put('room', room);
  return action === 'sync' || action === 'remove' ? roster(room) : reply(200);
}

function roster(room) {
  return reply(200, { guests: room.guests.map(({ id, box }) => ({ id, box })) });
}
