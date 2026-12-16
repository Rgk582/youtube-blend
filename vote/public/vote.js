import { purgeExpired, readEntry, startJoin, finishJoin, dropEntry, shouldApply, seqsFromView, randomId, backoff } from './store.js';

const code = location.pathname.split('/')[2] ?? '';
const api = path => `/api/sessions/${encodeURIComponent(code)}${path}`;
const POLL_MS = 2000;
const $ = id => document.getElementById(id);

let storage;
try { storage = window.localStorage; storage.length; } catch { storage = null; }
// Without localStorage the page still works for one visit, it just can't resume after a reload.
const mem = new Map();
const store = storage ?? {
  get length() { return mem.size; }, key: i => [...mem.keys()][i] ?? null,
  getItem: k => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, String(v)), removeItem: k => mem.delete(k),
};

const s = {
  identity: 0,          // bumps on every identity change; late responses for an old one are ignored
  key: null,
  joinId: null,
  view: null,
  version: 0,
  screen: 'loading',    // loading | join | full | live | endedOpen | endedLive
  joining: false,
  joinError: '',        // validation message under the field
  joinFailed: false,
  joinedInRating: false,
  everLive: false,
  round: null,
  mode: 'fill',         // fill | review | waiting
  pos: 0,
  seqs: {},
  pending: null,        // { videoId, value, seq, round, state: 'saving' | 'failed' }
  choice: null,         // unsaved rating
  notice: '',           // one-off text shown under the heading
  conn: '',             // '' | offline | error | throttled
  attempt: 0,
  drawPlayed: false,
  animating: false,
  lastSig: '',
};

let pollTimer = null;
let animTimer = null;

// Network

async function request(method, path, body) {
  const headers = {};
  if (s.key) headers.Authorization = `Bearer ${s.key}`;
  if (body) headers['Content-Type'] = 'application/json';
  const res = await fetch(api(path), { method, headers, body: body && JSON.stringify(body), cache: 'no-store', credentials: 'omit' });
  const data = res.status === 204 ? null : await res.json().catch(() => null);
  return { status: res.status, data };
}

function setConn(next) {
  if (s.conn === next) return;
  const was = s.conn;
  s.conn = next;
  const text = { offline: "You're offline. Reconnecting…", error: "Couldn't update voting. Reconnecting…", throttled: 'Too many requests. Retrying…' }[next];
  $('conn').textContent = text ?? '';
  if (text) announce(text);
  else if (was) announce('Connected.');
}

function schedule(ms = POLL_MS) {
  clearTimeout(pollTimer);
  if (['endedOpen', 'endedLive', 'full'].includes(s.screen)) return;
  if (document.visibilityState !== 'visible') return;
  pollTimer = setTimeout(poll, ms);
}

async function poll() {
  const identity = s.identity;
  try {
    const since = s.view && s.view.phase !== 'ended' ? `?since=${s.version}` : '';
    const { status, data } = await request('GET', `/state${since}`);
    if (identity !== s.identity) return;
    if (status === 429) {
      setConn('throttled');
      return schedule(backoff(s.attempt++));
    }
    s.attempt = 0;
    if (status === 404) return showGone();
    if (status === 401) return dropIdentity();
    if (status >= 500 || (status !== 200 && status !== 204)) throw new Error(String(status));
    setConn('');
    if (status === 200) accept(data, identity);
  } catch {
    if (identity !== s.identity) return;
    setConn(navigator.onLine === false ? 'offline' : 'error');
  }
  checkExpiry();
  schedule();
}

// State

function accept(view, identity) {
  if (!shouldApply({ identity: s.identity, version: s.version }, { identity, version: view.version })) return;
  const prev = s.view;
  s.view = view;
  s.version = view.version;
  if (view.phase === 'ended') {
    dropEntry(store, code);
    s.screen = s.everLive ? 'endedLive' : 'endedOpen';
    closeDialog();
    return render();
  }
  if (view.round !== s.round) {
    // New phase: fresh ballot, counters restored from the server, any pending edit discarded.
    if (s.round !== null && s.pending && s.pending.round !== view.round) s.notice = 'This round has closed.';
    else if (s.round !== null) s.notice = '';
    s.round = view.round;
    s.seqs = {};
    s.pending = null;
    s.choice = null;
    s.pos = 0;
    s.mode = 'fill';
    if (s.key && isComplete()) s.mode = 'waiting';
    else if (s.key) s.pos = firstUnanswered();
  }
  s.seqs = seqsFromView(view, s.seqs);
  const joinable = ['swipe', 'needsCandidates', 'rating'].includes(view.phase);
  if (!s.key) s.screen = joinable ? (view.full ? 'full' : 'join') : 'live';
  else s.screen = 'live';
  if (s.screen === 'live' || s.screen === 'join') s.everLive = true;
  if (prev && prev.phase !== view.phase) announcePhase(view);
  render(prev?.phase !== view.phase);
}

function checkExpiry() {
  const exp = s.view?.expiresAt ?? readEntry(store, code, 0)?.expiresAt;
  if (exp && Date.now() >= exp && !['endedOpen', 'endedLive'].includes(s.screen)) {
    dropEntry(store, code);
    s.screen = 'endedOpen';
    closeDialog();
    render(true);
  }
}

function showGone() {
  dropEntry(store, code);
  s.screen = 'endedOpen';
  s.view = null;
  closeDialog();
  render(true);
}

// Forget this browser's voter for this session and read the public state again.
function dropIdentity() {
  dropEntry(store, code);
  s.identity += 1;
  Object.assign(s, { key: null, joinId: null, view: null, version: 0, round: null, seqs: {}, pending: null, choice: null, notice: '', joining: false, joinFailed: false, joinedInRating: false });
  s.screen = 'loading';
  render();
  return poll();
}

const items = () => (s.view?.phase === 'swipe' ? s.view.candidates : s.view?.phase === 'rating' ? s.view.finalists : []) ?? [];
const answers = () => s.view?.me?.answers ?? {};
const answeredCount = () => items().filter(c => answers()[c.id]).length;
const isComplete = () => items().length > 0 && answeredCount() === items().length;
function firstUnanswered(from = 0) {
  const list = items();
  for (let k = 0; k < list.length; k++) {
    const i = (from + k) % list.length;
    if (!answers()[list[i].id]) return i;
  }
  return 0;
}

// Join

async function join(name) {
  const now = Date.now();
  const entry = readEntry(store, code, now);
  if (!entry?.joinId) s.joinId = startJoin(store, code, randomId(), now).joinId;
  else s.joinId = entry.joinId;
  s.joining = true;
  s.joinFailed = false;
  s.joinError = '';
  render();
  const identity = s.identity;
  const { joinId } = s;
  const wasRating = s.view?.phase === 'rating';
  for (let attempt = 0; ; attempt++) {
    let res;
    try {
      res = await request('POST', '/join', { name, joinId });
    } catch {
      if (identity !== s.identity) return;
      // Lost response: retry with the same joinId so the server returns the same voter.
      setConn(navigator.onLine === false ? 'offline' : 'error');
      await sleep(backoff(Math.min(attempt, 3)));
      continue;
    }
    if (identity !== s.identity) return;
    if (res.status === 429) { setConn('throttled'); await sleep(backoff(attempt)); continue; }
    setConn('');
    s.joining = false;
    if (res.status === 200) {
      finishJoin(store, code, res.data.voterKey, res.data.expiresAt);
      s.key = res.data.voterKey;
      s.joinId = null;
      s.identity += 1;
      s.version = 0;
      s.round = null;
      s.joinedInRating = wasRating || res.data.view.phase === 'rating';
      accept(res.data.view, s.identity);
      focusHeading();
      return schedule();
    }
    if (res.status === 404) return showGone();
    if (res.status === 400) {
      s.joinError = 'Enter a name with 1 to 24 characters.';
      render();
      return focusField();
    }
    if (res.status === 409) {
      // Full or closed: the keyless state shows Vote Full or the outcome.
      if (res.data?.error === 'full') { s.screen = 'full'; render(true); }
      return poll();
    }
    s.joinFailed = true;
    render();
    return;
  }
}

const sleep = ms => new Promise(r => setTimeout(r, ms));

// Saving answers and ratings

async function save(videoId, value, retry = false) {
  const phase = s.view.phase;
  if (s.pending?.state === 'saving') return;
  const saved = answers()[videoId];
  const savedValue = saved && (phase === 'rating' ? saved.score : saved.yes);
  if (!retry && saved && savedValue === value) return advance();
  const seq = retry ? s.pending.seq : (s.seqs[videoId] ?? 0) + 1;
  s.seqs[videoId] = seq;
  s.pending = { videoId, value, seq, round: s.view.round, state: 'saving' };
  render();
  const identity = s.identity;
  const body = phase === 'rating'
    ? { round: s.pending.round, seq, videoId, score: value }
    : { round: s.pending.round, seq, videoId, yes: value };
  for (let attempt = 0; ; attempt++) {
    let res;
    try {
      res = await request('POST', phase === 'rating' ? '/rate' : '/vote', body);
    } catch {
      if (identity !== s.identity) return;
      return reconcile(identity);
    }
    if (identity !== s.identity) return;
    if (res.status === 429) { setConn('throttled'); await sleep(backoff(attempt)); continue; }
    setConn('');
    if (res.status === 200) {
      const round = s.round;
      // accept() sees the pending edit, so a save answered after a round change shows "This round has closed."
      accept(res.data, identity);
      s.pending = null;
      s.choice = null;
      if (s.round === round) advance(); else render();
      return;
    }
    if (res.status === 404) return showGone();
    if (res.status === 401) return dropIdentity();
    if (res.status === 409 || res.status === 400) {
      // Conflicting seq, closed round or future round: reload before allowing another edit.
      const round = s.pending.round;
      s.pending = null;
      s.choice = null;
      await reload(identity);
      if (identity !== s.identity) return;
      s.notice = s.round === round
        ? (phase === 'rating' ? "Your rating wasn't saved. We reloaded your ratings." : "Your answer wasn't saved. We reloaded your answers.")
        : 'This round has closed.';
      render();
      return alertOnce(s.notice);
    }
    s.pending.state = 'failed';
    render();
    return alertOnce(phase === 'rating' ? "Couldn't save your rating." : "Couldn't save your answer.");
  }
}

async function reload(identity) {
  try {
    const { status, data } = await request('GET', '/state');
    if (identity !== s.identity) return;
    if (status === 200) {
      s.version = 0; // force apply even if the version did not move
      accept(data, identity);
    }
  } catch { /* the poll loop reconnects */ }
}

// The save may or may not have landed: check the server before offering Try Again.
async function reconcile(identity) {
  const p = s.pending;
  setConn(navigator.onLine === false ? 'offline' : 'error');
  await reload(identity);
  if (identity !== s.identity || !p) return;
  if (s.round !== p.round) return;
  const got = answers()[p.videoId];
  if (got && got.seq >= p.seq) {
    s.pending = null;
    s.choice = null;
    render();
    return advance();
  }
  s.pending = { ...p, state: 'failed' };
  render();
  alertOnce(s.view.phase === 'rating' ? "Couldn't save your rating." : "Couldn't save your answer.");
}

function advance() {
  const list = items();
  if (s.mode === 'review') {
    if (s.pos < list.length - 1) s.pos += 1;
  } else if (isComplete()) {
    s.mode = 'waiting';
  } else {
    s.pos = firstUnanswered(s.pos + 1);
  }
  s.notice = '';
  render();
  if (s.mode === 'waiting') focusHeading(); else focusCandidate();
}

// Rendering

function el(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v === false || v == null) continue;
    if (k === 'class') node.className = v;
    else if (k.startsWith('on')) node.addEventListener(k.slice(2), v);
    else node.setAttribute(k, v === true ? '' : v);
  }
  for (const c of children.flat()) if (c != null && c !== false) node.append(typeof c === 'string' ? document.createTextNode(c) : c);
  return node;
}

const p = (text, cls) => el('p', { class: cls }, text);

function thumbnail(url) {
  try {
    const u = new URL(url);
    if (u.protocol !== 'https:' || !(u.hostname === 'i.ytimg.com' || u.hostname.endsWith('.ytimg.com'))) return null;
  } catch {
    return null;
  }
  const img = el('img', { src: url, alt: '', referrerpolicy: 'no-referrer', decoding: 'async', class: 'thumb' });
  img.addEventListener('error', () => img.remove());
  return img;
}

function candidateBlock(c, headingLevel = 'h2') {
  return el('div', { class: 'candidate' },
    c.thumb ? thumbnail(c.thumb) : null,
    el(headingLevel, { class: 'title', tabindex: '-1', id: 'candidate-title' }, c.title),
    p(c.channel, 'quiet'),
    p('Videos from YouTube', 'quiet credit'));
}

const heading = text => el('h1', { tabindex: '-1', id: 'heading' }, text);
const button = (label, onclick, attrs = {}) => el('button', { type: 'button', onclick, ...attrs }, label);

function nav(list) {
  const row = el('div', { class: 'row' });
  const current = answers()[list[s.pos].id];
  if (s.pos > 0) row.append(button('Previous', () => { s.pos -= 1; s.choice = null; s.notice = ''; render(); focusCandidate(); }));
  if (s.pos < list.length - 1 && (current || s.mode === 'review')) row.append(button('Next', () => { s.pos += 1; s.choice = null; s.notice = ''; render(); focusCandidate(); }));
  if (s.mode === 'review' && s.pos === list.length - 1) {
    row.append(button('Done', () => {
      s.mode = isComplete() ? 'waiting' : 'fill';
      if (s.mode === 'fill') s.pos = firstUnanswered();
      s.choice = null;
      render();
      if (s.mode === 'waiting') focusHeading(); else focusCandidate();
    }));
  }
  return row.childNodes.length ? row : null;
}

function saveStatus(kind) {
  const pd = s.pending;
  if (!pd || pd.videoId !== items()[s.pos]?.id) return null;
  if (pd.state === 'saving') return p('Saving…', 'quiet');
  return el('div', { class: 'error-block' },
    p(kind === 'rating' ? "Couldn't save your rating." : "Couldn't save your answer.", 'alert'),
    button('Try Again', () => save(pd.videoId, pd.value, true)));
}

function swipeScreen() {
  const list = s.view.candidates;
  const n = list.length;
  if (s.mode === 'waiting') {
    return [heading('Swipe Round'), p(`${answeredCount()} of ${n} answered`, 'quiet'), p('Waiting for the host to close this round.'),
      button('Review Answers', () => { s.mode = 'review'; s.pos = Math.max(0, list.findIndex(c => answers()[c.id])); render(); focusCandidate(); })];
  }
  const c = list[s.pos];
  const saved = answers()[c.id];
  const busy = s.pending?.state === 'saving';
  const shown = s.pending?.videoId === c.id ? s.pending.value : saved?.yes;
  const fresh = s.view.set === 2 && answeredCount() === 0 && s.pos === 0
    ? (n === 1 ? "Nobody voted yes. Here's one fresh pick." : `Nobody voted yes. Here are ${n} fresh picks.`) : null;
  return [
    heading('Swipe Round'),
    fresh && p(fresh),
    s.notice && p(s.notice),
    p(`Pick ${s.pos + 1} of ${n}`, 'quiet'),
    p(`${answeredCount()} of ${n} answered`, 'quiet'),
    candidateBlock(c),
    el('fieldset', { class: 'choices' },
      el('legend', {}, 'Would you watch this?'),
      el('div', { class: 'row equal' },
        button('No', () => save(c.id, false), { 'aria-pressed': String(shown === false), disabled: busy, 'data-focus': 'no' }),
        button('Yes', () => save(c.id, true), { 'aria-pressed': String(shown === true), disabled: busy, 'data-focus': 'yes' }))),
    saved && p(`Your answer is ${saved.yes ? 'Yes' : 'No'}.`),
    saveStatus('swipe'),
    nav(list),
  ];
}

function ratingScreen() {
  const list = s.view.finalists;
  const n = list.length;
  const intro = s.joinedInRating && answeredCount() === 0 ? p('The swipe round is over. Rate the finalists.') : null;
  if (s.mode === 'waiting') {
    return [heading('Rating Round'), p(`${answeredCount()} of ${n} rated`, 'quiet'), p('Waiting for the host to close this round.'),
      button('Review Ratings', () => { s.mode = 'review'; s.pos = Math.max(0, list.findIndex(c => answers()[c.id])); render(); focusCandidate(); })];
  }
  const c = list[s.pos];
  const saved = answers()[c.id];
  const busy = s.pending?.state === 'saving';
  const value = s.choice ?? (s.pending?.videoId === c.id ? s.pending.value : saved?.score) ?? null;
  const grid = el('div', { class: 'scores' });
  for (let i = 1; i <= 10; i++) {
    const input = el('input', { type: 'radio', name: 'score', value: String(i), id: `score-${i}`, checked: value === i, disabled: busy });
    input.addEventListener('change', () => { s.choice = i; render(); document.getElementById(`score-${i}`)?.focus(); });
    grid.append(el('label', { class: 'score', for: `score-${i}` }, input, el('span', {}, String(i))));
  }
  const form = el('form', { class: 'rating', onsubmit: e => { e.preventDefault(); if (value != null) save(c.id, value); } },
    el('fieldset', { class: 'choices' },
      el('legend', {}, 'Rate This Video'),
      p('1 is lowest. 10 is highest.', 'quiet'),
      p('Missing ratings count as 5.', 'quiet'),
      grid),
    saved && p(`Your rating is ${saved.score}.`),
    el('button', { type: 'submit', class: 'primary', disabled: value == null || busy }, 'Save Rating'));
  return [
    heading('Rating Round'),
    intro,
    s.notice && p(s.notice),
    p(`Finalist ${s.pos + 1} of ${n}`, 'quiet'),
    p(`${answeredCount()} of ${n} rated`, 'quiet'),
    candidateBlock(c),
    form,
    saveStatus('rating'),
    nav(list),
  ];
}

const drawSentence = t => (t.kind === 'coin' ? `The coin landed on ${t.face}.` : `The die landed on ${t.roll}.`);

function drawScreen(view) {
  const t = view.result.tiebreak;
  const byId = new Map(view.finalists.map(f => [f.id, f]));
  const labels = t.kind === 'coin' ? ['Heads', 'Tails'] : ['1 or 2', '3 or 4', '5 or 6'];
  const face = t.kind === 'coin' ? (t.face === 'heads' ? 'Heads' : 'Tails') : String(t.roll);
  return [
    heading(t.kind === 'coin' ? 'Coin Flip' : 'Dice Roll'),
    el('dl', { class: 'mapping' }, t.options.map((id, i) => [el('dt', {}, labels[i]), el('dd', {}, byId.get(id)?.title ?? '')])),
    el('div', { class: `draw ${t.kind}`, 'aria-hidden': 'true' }, el('span', {}, face)),
  ];
}

function resultScreen(view) {
  const r = view.result;
  const byId = new Map(view.finalists.map(f => [f.id, f]));
  const out = [heading('Winner')];
  if (r.tiebreak) out.push(p(drawSentence(r.tiebreak)));
  out.push(candidateBlock(r.winner),
    el('a', { class: 'button primary', href: `https://www.youtube.com/watch?v=${encodeURIComponent(r.winner.id)}`, rel: 'noopener noreferrer' }, 'Open in YouTube'));
  if (r.totals) {
    out.push(el('h2', {}, 'Final Scores'), el('ul', { class: 'scores-list' },
      r.totals.map(t => el('li', {}, el('span', {}, byId.get(t.id)?.title ?? ''), el('span', { class: 'quiet' }, t.total === 1 ? '1 point' : `${t.total} points`)))));
  }
  return out;
}

function joinScreen() {
  const input = el('input', { type: 'text', id: 'name', name: 'name', autocomplete: 'nickname', maxlength: '64', required: true,
    'aria-invalid': s.joinError ? 'true' : null, 'aria-describedby': s.joinError ? 'name-error name-help' : 'name-help', readonly: s.joining });
  input.value = $('name')?.value ?? '';
  const form = el('form', { class: 'join', novalidate: true, onsubmit: e => {
    e.preventDefault();
    if (s.joining) return;
    const name = input.value.replace(/\p{Cc}/gu, '').trim();
    const len = [...name].length;
    if (len < 1 || len > 24) { s.joinError = 'Enter a name with 1 to 24 characters.'; render(); return focusField(); }
    join(name);
  } },
  el('label', { for: 'name' }, 'Your Name'),
  input,
  el('p', { id: 'name-help', class: 'quiet' }, "Only the phone's owner sees the name you enter."),
  s.joinError && el('p', { id: 'name-error', class: 'alert' }, s.joinError),
  el('button', { type: 'submit', class: 'primary', disabled: s.joining }, s.joining ? 'Joining…' : 'Join Voting'));
  const out = [heading('Join Voting'), form];
  if (s.joinFailed) out.push(el('div', { class: 'error-block', role: 'alert' }, p("Couldn't join voting.", 'alert'), button('Try Again', () => form.requestSubmit())));
  return out;
}

function liveScreen() {
  const v = s.view;
  if (v.phase === 'swipe') return swipeScreen();
  if (v.phase === 'rating') return ratingScreen();
  if (v.phase === 'needsCandidates') return [heading('Fresh Picks'), p('Nobody voted yes.'), p('Waiting for fresh picks.')];
  if (v.phase === 'noPick') return [heading('No pick this time'), p('Nobody voted yes.')];
  if (v.phase === 'result') return s.animating ? drawScreen(v) : resultScreen(v);
  return [];
}

function screenContent() {
  switch (s.screen) {
    case 'loading': return [heading('Loading vote…')];
    case 'endedOpen': return [heading('This vote has ended')];
    case 'endedLive': return [heading('Voting has ended')];
    case 'full': return [heading('Vote Full'), p('30 people have joined.'), p("There's no room for another voter.")];
    case 'join': return joinScreen();
    default: return liveScreen();
  }
}

// Rebuilds the view only when what it shows changed, so polls never disturb focus.
function render(phaseChanged = false) {
  // Other voters' changes only move the version, so it is left out.
  const sig = JSON.stringify([s.screen, { ...s.view, version: 0 }, s.mode, s.pos, s.pending, s.choice, s.notice, s.joining, s.joinError, s.joinFailed, s.animating]);
  if (sig === s.lastSig) return;
  s.lastSig = sig;
  const focused = document.activeElement?.getAttribute?.('data-focus') ?? (document.activeElement?.id || null);
  const root = $('view');
  root.replaceChildren(...screenContent().flat().filter(Boolean));
  const joined = Boolean(s.key) && s.screen === 'live';
  $('not-you').hidden = !joined;
  $('storage-note').hidden = !(joined || s.screen === 'join');
  if (phaseChanged) focusHeading();
  else if (focused) (root.querySelector(`[data-focus="${focused}"]`) ?? document.getElementById(focused))?.focus({ preventScroll: true });
}

function focusHeading() { $('heading')?.focus(); }
function focusCandidate() { $('candidate-title')?.focus(); }
function focusField() { $('name')?.focus(); }

let lastAnnounced = '';
function announce(text) {
  if (!text || text === lastAnnounced) return;
  lastAnnounced = text;
  $('live').textContent = text;
}

function alertOnce(text) {
  const box = $('alert');
  box.textContent = '';
  setTimeout(() => { box.textContent = text; }, 50);
}

function announcePhase(view) {
  if (view.phase === 'swipe') announce(view.set === 2 ? 'Swipe Round. Fresh picks.' : 'Swipe Round');
  else if (view.phase === 'rating') announce('Rating Round');
  else if (view.phase === 'needsCandidates') announce('Nobody voted yes. Waiting for fresh picks.');
  else if (view.phase === 'noPick') announce('No pick this time');
  else if (view.phase === 'result') {
    const t = view.result.tiebreak;
    if (t && !window.matchMedia('(prefers-reduced-motion: reduce)').matches && !s.drawPlayed) playDraw();
    announce(`${t ? `${drawSentence(t)} ` : ''}Winner: ${view.result.winner.title}`);
  }
}

// Plays the stored coin flip or die roll once on a live transition: 700 ms turn, 200 ms hold.
function playDraw() {
  s.drawPlayed = true;
  s.animating = true;
  clearTimeout(animTimer);
  animTimer = setTimeout(() => { s.animating = false; render(true); }, 900);
}

// "Not you? Join with another name"

function closeDialog() {
  const d = $('switch');
  if (d?.open) d.close();
}

let switching = false;

function setupDialog() {
  const d = $('switch');
  $('not-you').addEventListener('click', () => {
    d.showModal();
    $('switch-title').focus();
  });
  $('switch-cancel').addEventListener('click', () => d.close());
  d.addEventListener('close', () => {
    if (!switching && !$('not-you').hidden) $('not-you').focus();
    switching = false;
  });
  $('switch-confirm').addEventListener('click', async () => {
    switching = true;
    d.close();
    await dropIdentity();
    if (s.screen === 'join') focusField();
  });
}

// Start

function start() {
  setupDialog();
  const now = Date.now();
  if (storage) purgeExpired(storage, now);
  const entry = readEntry(store, code, now);
  if (entry?.voterKey) s.key = entry.voterKey;
  render();
  if (!/^[A-Za-z0-9_-]{32}$/.test(code)) return showGone();
  // A join whose response was lost keeps its joinId in the entry, and the next submit reuses it.
  poll();
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') { clearTimeout(pollTimer); poll(); }
    else clearTimeout(pollTimer);
  });
  window.addEventListener('online', () => { clearTimeout(pollTimer); poll(); });
  setInterval(checkExpiry, 30000);
}

start();
