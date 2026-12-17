# Blend vote server

Cloudflare Worker with one SQLite-backed Durable Object per vote session, serving the voter page at `https://vote.ryanhq.me/s/<code>`. The wire contract for the iPhone app is in [API.md](API.md).

- `src/logic.js`: the vote rules as pure functions.
- `src/codes.js`: signed session codes and random keys.
- `src/worker.js`: routes, validation, rate limits, headers and the `VoteSession` Durable Object.
- `public/`: the voter page (`index.html`, `vote.js`, `vote.css`, and `store.js` for its testable helpers).

Needs Node 22 or later.

## Tests

From the repo root:

```sh
node --test vote/test/
```

No install is needed for the tests. CI runs the same command (`.github/workflows/vote-test.yml`) on every push that touches `vote/`.

## Run locally

```sh
cd vote
npm ci
cp .dev.vars.example .dev.vars   # dev-only CODE_KEY, gitignored
npx wrangler dev
```

Then, in another terminal:

```sh
node scripts/e2e.mjs http://localhost:8787
```

It plays four sessions with a host and 4 voters (a normal run, a coin-flip tie, a set with no yes followed by a second set, and End Voting), checks the security headers, and exits 0 only if every check passed. The voter page is at `http://localhost:8787/s/<code>`; the code comes from `POST /api/sessions`.

Local runs keep their Durable Object data under `vote/.wrangler/` (gitignored).

## Deploy (owner only)

Run these from `vote/` on the MacBook.

1. Sign in to Cloudflare: `npx wrangler login`
2. Create the session code key once, before the first deploy. It is stored only as a Cloudflare Worker secret named `CODE_KEY`; it is never printed, written to a file or committed:

   ```sh
   openssl rand -base64 32 | npx wrangler secret put CODE_KEY
   ```

   If `wrangler secret put` reports that the Worker does not exist yet, run `npx wrangler deploy` once, then this command, then deploy again.
3. Deploy: `npx wrangler deploy`. This creates the Worker `blend-vote`, the `VoteSession` Durable Object class, the three rate limiters and the custom domain `vote.ryanhq.me` (the `ryanhq.me` zone must be on the same Cloudflare account).
4. Burst check of the creation limiter, on its own first. It sends 20 creations at once, expects at least one 429, ends every session it created, then waits 60 seconds:

   ```sh
   node scripts/burst.mjs https://vote.ryanhq.me
   ```

5. End-to-end check against the live domain:

   ```sh
   node scripts/e2e.mjs https://vote.ryanhq.me
   ```

Rotating `CODE_KEY` (repeat step 2 and deploy) makes every existing vote link stop working.

## Privacy

The voting ballot uses no cookies, analytics, third-party scripts or fonts. Workers Logs are off and the Worker logs nothing itself; client IP addresses are used only as rate-limit keys and never stored. Cloudflare's own platform logs are outside this code. A session's data is deleted 24 hours after creation, and if that fails the Durable Object alarm retries every hour. Ending a vote drops its names, answers and candidates at once.

## Optional Gemini discovery

Only the existing `blend-vote` Worker handles `POST /api/discovery`. Set two separate Worker secrets, `GEMINI_API_KEY` (restricted to Gemini) and `DISCOVERY_ACCESS` (a random host code of at least 128 bits). Never use the Gemini key as the host code. Leave `CODE_KEY` alone. Without both secrets discovery returns 503 and voting remains available.

The host enters the code once on the phone. The Worker accepts only a topic list and optional candidate metadata. A dedicated object stores daily and monthly counters only. Limits are 20 requests per UTC day and 200 per UTC month, including failures. Most searches use two Gemini calls. This is a request cap, not a billing guarantee. Check the project's billing account and credit eligibility before enabling it.

## Friend invitations

The host needs one ready YouTube account. Invite Friends shares a four-hour link for up to 12 visitors. The fragment carries the host's public P-256 key. Guests derive an AES-GCM key using ephemeral ECDH and SHA-256. Only the running host app holds the private key. Leaving the app in the background pauses roster updates. Terminating it discards the private key.

Manual interests work without Google setup. To enable browser authorization, configure a Google OAuth **Web application** client in the Blend project with authorized JavaScript origin `https://vote.ryanhq.me` and the YouTube read-only scope. Bind its public client ID as `GOOGLE_WEB_CLIENT_ID` on the blend-vote Worker. Never provide a client secret. The invitation page loads Google Identity Services when configured. Test with a real account before sharing publicly.
