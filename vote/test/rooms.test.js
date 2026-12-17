import { test } from 'node:test';
import assert from 'node:assert/strict';
import { makeEnv, client, candidates, T0 } from './helpers.js';
import { randomBase64url } from '../src/codes.js';
import { summarize, seal } from '../public/tastes.js';

test('only host sees encrypted submissions and joined guests get the ballot', async () => {
  const api = client(makeEnv().env);
  const { code, host } = (await api('POST','/api/rooms')).body;
  const call = (action,key,body={}) => api('POST','/api/rooms/'+code+'/'+action,{ key,body });
  const key = randomBase64url(), other = randomBase64url();
  const box = 'a'.repeat(256);
  assert.equal((await call('join',key,{box:'short'})).status,400);
  for (let i=0;i<2;i++) assert.equal((await call('join',key,{box})).status,200);
  assert.equal((await call('sync',key)).status,403);
  assert.equal((await call('wait',other)).status,404);
  assert.deepEqual((await call('wait',key)).body,{ vote:null });
  const { guests } = (await call('sync',host)).body;
  assert.equal(guests.length,1);
  assert.deepEqual(Object.keys(guests[0]).sort(),['box','id']);
  assert.equal((await call('sync',host,{vote:code})).status,400);
  const vote = (await api('POST','/api/sessions',{body:{candidates:candidates(2)}})).body.code;
  assert.equal((await call('sync',host,{vote})).status,200);
  assert.deepEqual((await call('wait',key)).body,{vote});
  assert.equal((await call('join',other,{box})).status,409);
  assert.equal((await call('end',key)).status,403);
  await call('remove',host,{id:guests[0].id});
  assert.equal((await call('wait',key)).status,404);
  await call('end',host);
  assert.equal((await call('sync',host)).status,404);
});

test('room expiry, leaving, capacity and invalid links',async()=>{
  let now=T0;
  const ctx=makeEnv({now:()=>now}), api=client(ctx.env);
  assert.equal((await api('POST','/api/rooms/invalid/wait')).status,404);
  assert.equal(ctx.calls.get,0);
  const { code, host, expiresAt }=(await api('POST','/api/rooms')).body;
  const post=(op,key)=>api('POST','/api/rooms/'+code+'/'+op,{key,body:{box:'b'.repeat(180)}});
  const guest=randomBase64url();
  await post('join',guest);
  await post('leave',guest);
  assert.deepEqual((await post('sync',host)).body.guests,[]);
  for(let i=0;i<12;i++) assert.equal((await post('join',randomBase64url())).status,200);
  assert.equal((await post('join',guest)).status,409);
  now=expiresAt;
  assert.equal((await post('sync',host)).status,404);
});

test('Google summary excludes tokens, titles and individual video IDs',async()=>{
  const send=async (url,options)=>{
    assert.equal(options.headers.Authorization,'Bearer private');
    assert.ok(url.startsWith('https://www.googleapis.com/youtube/v3/'));
    return Response.json({items:[{id:'video',snippet:{channelId:'channel',title:'secret',categoryId:'10',resourceId:{channelId:'sub'}}}]});
  };
  assert.deepEqual(await summarize('private',send),{topics:{10:1},channels:['sub'],likes:{channel:1}});
});

test('browser encryption produces a randomized sealed payload', async ()=>{
  const pair=await crypto.subtle.generateKey({name:'ECDH',namedCurve:'P-256'},true,['deriveBits']);
  const pub=Buffer.from(await crypto.subtle.exportKey('raw',pair.publicKey)).toString('base64');
  const profile={name:'Visitor',channels:[],topics:{10:1},likes:{}};
  const a=await seal(pub,'code',profile);
  assert.notEqual(a,await seal(pub,'code',profile));
  assert.ok(!Buffer.from(a,'base64').includes('Visitor'));
});

test('Google is opt-in to configure and its script is restricted to the invite page', async () => {
  const { env } = makeEnv();
  env.ASSETS = { fetch: async () => new Response('page') };
  const api = client(env);
  assert.deepEqual((await api('GET', '/api/invite-config')).body, { client: null });
  env.GOOGLE_WEB_CLIENT_ID = 'example.apps.googleusercontent.com';
  const config = await api('GET', '/api/invite-config');
  assert.deepEqual(config.body, { client: env.GOOGLE_WEB_CLIENT_ID });
  assert.equal(config.headers.get('cache-control'), 'no-store');
  const invite = await api('GET', '/invite/' + 'a'.repeat(32));
  assert.match(invite.headers.get('content-security-policy'), /accounts\.google\.com\/gsi\/client/);
  const ballot = await api('GET', '/s/' + 'a'.repeat(32));
  assert.doesNotMatch(ballot.headers.get('content-security-policy'), /accounts\.google\.com/);
});
