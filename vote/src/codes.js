// Session codes: 16 random bytes + first 8 bytes of HMAC-SHA256 over them, base64url (32 chars).
// The Worker can reject made-up codes without waking a Durable Object.

const enc = bytes => btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

function dec(str) {
  const bin = atob(str.replace(/-/g, '+').replace(/_/g, '/'));
  return Uint8Array.from(bin, ch => ch.charCodeAt(0));
}

export const randomBase64url = (n = 16) => enc(crypto.getRandomValues(new Uint8Array(n)));

// 16 bytes in canonical base64url: 21 free chars, then one whose low 4 bits are zero.
export const KEY_RE = /^[A-Za-z0-9_-]{21}[AQgw]$/;
const CODE_RE = /^[A-Za-z0-9_-]{32}$/;

function hmacKey(secret) {
  // Without this a missing secret could sign with an empty key, and anyone could forge codes.
  if (!secret) throw new Error('CODE_KEY is not set');
  return crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
}

async function tag(secret, body) {
  const sig = new Uint8Array(await crypto.subtle.sign('HMAC', await hmacKey(secret), body));
  return sig.slice(0, 8);
}

export async function makeCode(secret) {
  const body = crypto.getRandomValues(new Uint8Array(16));
  const out = new Uint8Array(24);
  out.set(body);
  out.set(await tag(secret, body), 16);
  return enc(out);
}

export async function verifyCode(secret, code) {
  if (typeof code !== 'string' || !CODE_RE.test(code)) return false;
  const bytes = dec(code);
  const expected = await tag(secret, bytes.slice(0, 16));
  let diff = 0;
  for (let i = 0; i < 8; i++) diff |= expected[i] ^ bytes[16 + i];
  return diff === 0;
}

// Uniform integer in [0, n) from crypto.getRandomValues, rejecting the biased tail.
export function randomInt(n) {
  const limit = Math.floor(0x100000000 / n) * n;
  const buf = new Uint32Array(1);
  do crypto.getRandomValues(buf); while (buf[0] >= limit);
  return buf[0] % n;
}
