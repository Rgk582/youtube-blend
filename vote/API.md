# Blend vote server: wire contract

Base URL: `https://vote.ryanhq.me`. All API routes are under `/api`, take and return JSON (`Content-Type: application/json`), and send `Cache-Control: no-store`. Times are Unix milliseconds (UTC) as JSON numbers.

## Conventions

| Item | Format |
|---|---|
| `code` | Session code, 32 characters of base64url (`[A-Za-z0-9_-]{32}`). 16 random bytes plus 8 bytes of signature. |
| `hostKey`, `voterKey`, `joinId` | 16 random bytes as unpadded base64url: exactly 22 characters, `^[A-Za-z0-9_-]{21}[AQgw]$`. |
| Auth | `Authorization: Bearer <hostKey or voterKey>`. Omit the header for keyless calls. |
| `version` | Integer. Goes up by one on every change to the session. Never goes down. |
| `round` | Integer, starts at 1. Goes up by one on every phase change. |
| Video ID | `^[A-Za-z0-9_-]{11}$`. |
| Body size | At most 16384 bytes, else 413. |

### Errors

Every error is a JSON body:

```json
{ "error": "future_round", "message": "That round has not started." }
```

`error` is a stable machine code; `message` is English for logs, not for display.

| Status | `error` codes | Meaning |
|---|---|---|
| 400 | `bad_json`, `bad_request`, `bad_candidates`, `duplicate_id`, `duplicate_rank`, `rank_order`, `bad_round`, `bad_seq`, `bad_yes`, `bad_score`, `not_in_round` | Invalid input. Do not retry unchanged. |
| 401 | `bad_key` | Key missing, malformed, unknown, or the wrong role for this route. |
| 404 | `not_found`, `ended` | Unknown, unsigned, expired or ended session (see each route). Treat as "This vote has ended". |
| 405 | `method` | Wrong HTTP method. |
| 409 | `future_round`, `wrong_phase`, `no_answers`, `seq_conflict`, `full`, `closed` | Conflicts with the session state. Read state, then decide. |
| 413 | `too_large` | Body over 16 KB. |
| 429 | `rate_limited` | Rate limited. Back off and retry (see Polling and retries). |
| 5xx | none guaranteed | Server or network problem. Retry with backoff. |

## Objects

### Candidate (sent by the app)

```json
{ "id": "dQw4w9WgXcQ", "title": "string, 1-200 chars", "channel": "string, 1-200 chars", "thumb": "https://i.ytimg.com/vi/.../mqdefault.jpg", "rank": 1 }
```

| Field | Type | Rule |
|---|---|---|
| `id` | string | Video ID. Unique across both sets of a session. |
| `title` | string | 1 to 200 UTF-16 code units. Longer is rejected with 400. |
| `channel` | string | 1 to 200 UTF-16 code units. Longer is rejected with 400. |
| `thumb` | string or null, optional | Must be `https:` on `i.ytimg.com` or another `*.ytimg.com` host, no port or user info, at most 500 chars. Anything else is silently replaced by `null`. |
| `rank` | integer >= 1 | Position in the group's picks. Unique across both sets. Every rank in the second set must be higher than every rank in the first. |

Other fields are ignored and never stored. Candidates are stored and shown sorted by `rank`.

### Public candidate (in views)

```json
{ "id": "dQw4w9WgXcQ", "title": "string", "channel": "string", "thumb": "https://... or null" }
```

`rank` is never sent back; lists are already in rank order.

### View

Every state read and every successful write (except create and join, which wrap it) returns a view. Fields present depend on role and phase.

Always present:

| Field | Type | Notes |
|---|---|---|
| `version` | integer | |
| `round` | integer | |
| `phase` | string | `swipe`, `needsCandidates`, `rating`, `result`, `noPick`, `ended` |
| `expiresAt` | integer | 24 hours after creation. |

Present in every phase except `ended`:

| Field | Type | Notes |
|---|---|---|
| `set` | 1 or 2 | Which candidate set is or was last in play. |
| `full` | boolean | True when 30 voters have joined. |

By phase:

| Phase | Extra fields |
|---|---|
| `swipe` | `candidates`: array of public candidates (1 to 15) |
| `needsCandidates` | none |
| `rating` | `finalists`: array of 2 or 3 public candidates, rank order |
| `result` | `finalists` (1 to 3 public candidates, rank order; one item for an outright win), `result` (below) |
| `noPick` | none |
| `ended` | none (only the four fields above) |

`result`:

```json
{
  "winner": { "id": "...", "title": "...", "channel": "...", "thumb": null },
  "totals": [ { "id": "...", "total": 24 }, { "id": "...", "total": 24 } ],
  "tiebreak": { "kind": "coin", "face": "heads", "options": ["idA", "idB"] }
}
```

| Field | Type | Notes |
|---|---|---|
| `winner` | public candidate | |
| `totals` | array or null | `null` for an outright win from the swipe round. Otherwise one entry per finalist in rank order; missing ratings count as 5 for every voter joined at close. |
| `tiebreak` | object or null | `null` without a tie for the highest total. |
| `tiebreak.kind` | `"coin"` or `"dice"` | Coin for a 2-way tie, dice for a 3-way tie. |
| `tiebreak.options` | array of video IDs | The tied finalists in rank order. |
| `tiebreak.face` | `"heads"` or `"tails"` | Coin only. Heads is `options[0]`, tails is `options[1]`. |
| `tiebreak.roll` | integer 1-6 | Dice only. 1 or 2 is `options[0]`, 3 or 4 is `options[1]`, 5 or 6 is `options[2]`. |

Host role adds (every phase except `ended`):

```json
{
  "voters": [ { "name": "Sam", "finished": true }, { "name": "Sam (2)", "finished": false } ],
  "counts": { "joined": 2, "finished": 1, "answered": 2 }
}
```

| Field | Notes |
|---|---|
| `voters` | Join order. Repeated names get ` (2)`, ` (3)` and so on. `finished` is true when the voter has an answer for every current candidate (swipe) or a rating for every finalist (rating); false in other phases. |
| `counts.joined` | Number of voters. |
| `counts.finished` | Voters with `finished: true`. |
| `counts.answered` | Voters with at least one answer or rating in the current round. 0 in `swipe` means Close will be refused with `no_answers`. |

Voter role adds (every phase except `ended`):

```json
{ "me": { "answers": { "dQw4w9WgXcQ": { "yes": true, "seq": 3 } }, "finished": false } }
```

In `rating`, each answer is `{ "score": 7, "seq": 1 }`. Answers are cleared on every round change, so `answers` is `{}` in `needsCandidates`, `result` and `noPick`.

Keyless role: the common fields and the phase fields only. No `voters`, `counts` or `me`.

No view ever contains keys, `joinId`s, ranks, other voters' answers, or (outside the host role) any name.

## Routes

### `POST /api/sessions` (app, no key)

Request:

```json
{ "candidates": [ Candidate, ... ] }
```

1 to 15 candidates. Response 200:

```json
{ "code": "…32 chars…", "hostKey": "…22 chars…", "url": "https://vote.ryanhq.me/s/<code>", "expiresAt": 1797538691553 }
```

The host key is returned only here. Keep it in memory. Errors: 400 (`bad_request`, `duplicate_id`, `duplicate_rank`), 413, 429 (more than 5 creations per minute from one address).

### `GET /api/sessions/:code/state[?since=<version>]` (host, voter or no key)

Response 200: the view for the caller's role. With `since` equal to the current `version`, response 204 with no body. Errors: 401 `bad_key` (unknown key), 404 `not_found` (unknown, unsigned or expired code). An ended session answers 200 with `phase: "ended"` for any key or none.

### `POST /api/sessions/:code/join` (no key)

Request:

```json
{ "name": "Sam", "joinId": "…22 chars…" }
```

`name`: control characters removed, then trimmed, then 1 to 24 characters (code points). Response 200:

```json
{ "voterKey": "…22 chars…", "expiresAt": 1797538691553, "view": View }
```

`view` is the voter view. A repeated `joinId` returns the voter it already created (same `voterKey`) and adds nobody, in any phase except `ended`. Errors: 400 (bad name or `joinId`), 409 `full` (30 voters), 409 `closed` (phase `result` or `noPick`, new `joinId`), 404 `ended` or `not_found`. Allowed for new voters in `swipe`, `needsCandidates` and `rating`.

### `POST /api/sessions/:code/vote` (voter key)

```json
{ "round": 1, "seq": 1, "videoId": "dQw4w9WgXcQ", "yes": true }
```

### `POST /api/sessions/:code/rate` (voter key)

```json
{ "round": 3, "seq": 1, "videoId": "dQw4w9WgXcQ", "score": 7 }
```

`score` is an integer 1 to 10. For both routes, response 200 is the voter view. Rules, in order:

1. `round` lower than the current round: 200 with the current view, nothing changes.
2. `round` higher: 409 `future_round`.
3. Wrong phase (`vote` outside `swipe`, `rate` outside `rating`): 409 `wrong_phase`.
4. Video not in the current candidates (vote) or finalists (rate): 400 `not_in_round`.
5. `seq` (integer >= 1, counted per round, voter and video) lower than the highest accepted: 200, ignored. Equal with the same value: 200, no change (a retry). Equal with a different value: 409 `seq_conflict`. Higher: accepted.

### `POST /api/sessions/:code/close-round` (host key)

```json
{ "round": 1 }
```

Response 200: host view after the change. Older `round`: 200 with the current view, nothing changes (a retried close never closes the next round). Future `round`: 409 `future_round`. Errors: 409 `no_answers` (swipe round with no answer from anyone), 409 `wrong_phase` (nothing to close), 404 `ended`.

Swipe close: candidates with at least one yes, ordered by yes count then rank. 3 or more: top 3 go to `rating`. 2: both go to `rating`. 1: `result` with `totals: null`. 0: `needsCandidates` after set 1, `noPick` after set 2. Rating close: totals with 5 for missing ratings, highest wins, ties drawn as described under `result`.

### `POST /api/sessions/:code/candidates` (host key)

```json
{ "round": 2, "candidates": [ Candidate, ... ] }
```

0 to 15 candidates, only in `needsCandidates`. Empty moves to `noPick`. Otherwise starts swipe round with `set: 2` and all answers cleared. Response 200: host view. Older `round`: 200, no change. Errors: 409 `future_round`, 409 `wrong_phase`, 400 `duplicate_id` (also for an ID from set 1), `duplicate_rank`, `rank_order`, 404 `ended`.

### `POST /api/sessions/:code/end` (host key)

No body. Always 200 with `{ version, round, phase: "ended", expiresAt }`, from any phase, and again on repeats. All voters, names, answers and candidates are dropped at once; the rest is deleted at `expiresAt`.

## Expiry

At `expiresAt` the session is deleted and every route answers 404 `not_found`. The client should also treat `now >= expiresAt` as ended without asking.

## Polling and retries for the host app

- Poll `GET state?since=<last version>` every 2 seconds while the session is live and the app is active. 204 means nothing changed.
- Ignore any response whose `version` is lower than the highest you have applied, and any response for a session you ended or replaced.
- Send the current `round` with close and candidates. On a lost response, read state and retry only if `round` and `phase` still match; the server also makes a retried old-round request harmless.
- `end` takes no round and can be retried freely until it returns 200.
- On 429: wait 2 s, then double up to 30 s between attempts, and reset after a success. Limits: 5 creations per minute per address; 120 requests per minute per key; 120 keyless requests per minute per address. Polling every 2 s uses 30 per minute.
- On 5xx or network errors: keep the last confirmed view, retry with the same backoff.
- On 404 from any route: the session is gone; stop polling and show it as ended.
