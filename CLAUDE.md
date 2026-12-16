# YouTube Blend

Find YouTube videos that everyone in a group of friends in the same room will enjoy, from their YouTube likes, subscriptions and optional watch history, and play them as a shared queue.
Runs on: iPhone app (SwiftUI), tested locally with Xcode and released through GitHub Actions.

## Commands
Work on branch `fixes`. Prefer local Xcode and iPhone simulators. Run `swift test --package-path BlendCore` locally. For UI tests use a temporary project copy, since `python3 ci/add_uitests.py` edits project.yml. Run it before `xcodegen generate`, then use `xcodebuild test` with the Blend scheme and an available iPhone simulator. Keep generated files out of git.
GitHub Actions job branches are also available:
- `git push -qf origin fixes:wip` compiles (results on `ci-errors`), `fixes:coretest` runs `swift test` on BlendCore (`ci-core`), `fixes:fulltest` runs UI tests (`ci-fulltest`).
- Read results: `git fetch -q origin ci-errors && git show origin/ci-errors:status.txt` (0 = pass; check `commit.txt` matches HEAD, see `errors.txt`, `output.txt` or `results.txt`).
- Pushing `main` builds the unsigned `Blend.ipa` release: `gh api repos/Rgk582/youtube-blend/releases?per_page=1`.

## Conventions
- Make the smallest change that fully solves the task: use the ponytail skill.
- Before UI work, load the design-direction and antislop skills.

## Gotchas
- This repo is public. `PLAN.md`, `PLAN-REVIEW-LOG.md`, `SESSION.md` and `research/` are gitignored and stay local: never commit them, and skip the commit step when saving session context.
- Never put "YouTube" in the app's name or icon. The app is called Blend.

## Every session
- At the start: load saved context with /save-session-coding.
- Before a new piece of work: run /skill-finder for that task and use what fits.
- For a new task described loosely: offer /prompt-master first.
- At the end, or when asked: save context with /save-session-coding.
