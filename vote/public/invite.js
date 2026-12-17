import { randomId, readEntry, finishJoin, startJoin } from './store.js';
import { categories, summarize, seal } from './tastes.js';

const $ = id => document.getElementById(id);
const code = location.pathname.split('/')[2], host = location.hash.slice(1);
const savedKey = 'blend-tastes', visit = 'blend-room:' + code;
const selected = new Set();
const storage = type => { try { return window[type]; } catch { return null; } };
const local = storage('localStorage'), session = storage('sessionStorage');
let busy = false, timer, joined, saved, googleClient;
const status = text => { $('status').textContent = text; };
function load(store, key) {
  try {
    const data = JSON.parse(store.getItem(key));
    if (data?.until > Date.now()) return data;
    store.removeItem(key);
  } catch {}
}
function save(store, key, value) {
  try { if (value) store.setItem(key, JSON.stringify(value)); else store.removeItem(key); return true; }
  catch { return false; }
}
function lock(value) {
  busy = value;
  for (const el of document.querySelectorAll('#entry button, input')) el.disabled = value;
}
async function call(action, key, body = {}) {
  const response = await fetch('/api/rooms/'+code+'/'+action,{ method:'POST', cache:'no-store',
    headers:{ Authorization:'Bearer '+key, 'Content-Type':'application/json' }, body:JSON.stringify(body) });
  if (!response.ok) throw response.status;
  return response.json();
}
async function wait() {
  clearTimeout(timer);
  const current = joined;
  if (!current || document.hidden) return;
  if (current.until <= Date.now()) return end('This invitation has ended.');
  try {
    const { vote } = await call('wait',current.key);
    if (joined !== current) return;
    $('return').hidden = !vote || current.lastVote !== vote;
    if (vote && current.lastVote === vote) {
      $('return').onclick = () => location.assign('/s/'+vote);
    } else if (vote && /^[\w-]{32}$/.test(vote)) {
      const path = '/s/'+vote;
      try {
        const entry = readEntry(localStorage,vote,Date.now());
        if (!entry?.voterKey) {
          const joinId = entry?.joinId || startJoin(localStorage,vote,randomId(),Date.now()).joinId;
          const res = await fetch('/api/sessions/'+vote+'/join',{method:'POST',headers:{'Content-Type':'application/json'},
            body:JSON.stringify({ name:current.name, joinId })});
          if (res.status === 200) {
            const result = await res.json();
            finishJoin(localStorage,vote,result.voterKey,result.expiresAt);
          } else if (res.status === 404) throw 404;
        }
      } catch (err) {
        if (err === 404) { timer = setTimeout(wait,5000); return; }
      }
      if (joined === current) {
        current.lastVote = vote;
        save(session,visit,current);
        location.assign(path);
      }
      return;
    }
    status('');
  } catch (err) {
    if (err === 404) return end('This invitation has ended.');
    status('Reconnecting…');
  }
  timer = setTimeout(wait,4000);
}
function end(text) {
  joined = null;
  clearTimeout(timer);
  save(session,visit,null);
  $('waiting').hidden = $('entry').hidden = true;
  status(text);
}
function showJoined() {
  $('entry').hidden = true;
  $('waiting').hidden = false;
  $('hello').textContent = 'Welcome, '+joined.name+'.';
  status('');
  wait();
}
function name() {
  const value = $('name').value.trim();
  if (!value) { $('name').focus(); status('Enter your name first.'); }
  return value;
}
const guestKey = randomId();
async function join(profile) {
  const label = name();
  if (busy || !label || joined) return;
  lock(true);
  try {
    const box = await seal(host,code,{ name:label, ...profile });
    await call('join',guestKey,{ box });
    joined = { key:guestKey, name:label, until:Date.now()+14400000 };
    save(session,visit,joined);
    const remembered = save(local,savedKey,$('remember').checked ?
      { name:label, profile, until:profile === saved?.profile ? saved.until : Date.now()+604800000 } : null);
    showJoined();
    if (!remembered && $('remember').checked) status('This browser can’t save preferences.');
  } catch (err) {
    status(err === 409 ? 'This group is full or already voting.' : err === 404 ? 'This invitation ended.' : 'Couldn’t join. Check your connection and try again.');
  } finally { lock(false); }
}
$('leave').onclick = async () => {
  try { await call('leave',joined.key); end('You left the group.'); }
  catch { status('Couldn’t leave. Please try again.'); }
};
$('forget').onclick = () => {
  save(local,savedKey,null);
  saved = null;
  $('saved').hidden = true;
  $('remember').checked = false;
  $('name').value = '';
};
$('reuse').onclick = () => {
  if (saved.until <= Date.now()) return $('forget').click();
  return join(saved.profile);
};
$('guest').onclick = () => {
  if (!selected.size) return status('Choose at least one interest.');
  return join({ channels:[], likes:{}, topics:Object.fromEntries([...selected].map(id => [id,1])) });
};
for (const [id,label] of Object.entries(categories)) {
  const button = document.createElement('button');
  button.textContent = label;
  button.className = 'plain';
  button.setAttribute('aria-pressed','false');
  button.onclick = () => {
    if (selected.has(id)) selected.delete(id); else selected.add(id);
    button.setAttribute('aria-pressed',String(selected.has(id)));
  };
  $('choices').append(button);
}
async function setupGoogle() {
  const { client } = await (await fetch('/api/invite-config')).json();
  if (!client || !/^[\w-]+\.apps\.googleusercontent\.com$/.test(client)) return;
  const script = document.createElement('script');
  script.src = 'https://accounts.google.com/gsi/client';
  script.onload = () => {
    const failed = () => { lock(false); status('YouTube couldn’t connect. Try again or join as a guest.'); };
    googleClient = google.accounts.oauth2.initTokenClient({
      client_id:client, scope:'https://www.googleapis.com/auth/youtube.readonly',
      include_granted_scopes:false, error_callback:failed,
      callback:async response => {
        if (!response.access_token) return failed();
        lock(true);
        try {
          const profile = await summarize(response.access_token);
          lock(false);
          await join(profile);
        } catch { failed(); }
      }
    });
    $('google').hidden = false;
    $('authorize').onclick = () => { if (name()) googleClient.requestAccessToken(); };
  };
  document.head.append(script);
}
if (!code || !host) end('Open the full invitation link or scan the code again.');
else {
  saved = load(local,savedKey);
  joined = load(session,visit);
  if (joined) showJoined();
  else {
    status('');
    $('entry').hidden = false;
    if (saved) {
      $('name').value = saved.name;
      $('remember').checked = true;
      $('saved').hidden = false;
    }
    setupGoogle().catch(() => {});
  }
  document.addEventListener('visibilitychange', () => { if (!document.hidden) wait(); });
  window.addEventListener('pageshow', e => { if (e.persisted) wait(); });
}
