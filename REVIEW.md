# REVIEW.md: pr-composition-chrome-ext

What a review of a pull request here should look for. AGENTS.md says what the project is and how agents work; this file says what matters in review.

Failure here means the extension sends or reads something it promised not to, asks for more access than it needs, or miscounts a pull request without saying the data is partial.

## How to report

- Start with one line: "N issues (B blocking, M minor)". With nothing to fix, say "0 issues" and stop.
- Every finding cites `path:line` in this diff and says what breaks for a reviewer using the extension. Report only what you read in the code, never a guess from a name.
- At most 3 nits, last, under "Minor". Don't restate the pull request's description.
- Flag a change that breaks a rule in AGENTS.md or a promise in README.md, or that leaves a line there out of date.

## Always blocking

- Secrets or tokens anywhere.
- A test deleted, skipped or weakened so that a change passes, above all the checks for no network calls.
- A change to a workflow or to `scripts/package.mjs` that the pull request doesn't mention.
- A network call (`fetch`, `XMLHttpRequest`, `WebSocket`, `sendBeacon`, a remote script or image), a read of cookies or credentials, or storage beyond the category rules.
- A new permission or host pattern in `extension/manifest.json`, or a content script that loads outside the PR `/changes` route.
- A runtime dependency, or page text inserted as HTML instead of text.
- A change that moves or edits GitHub's own nodes instead of inserting extension-owned ones.

## Check

- Unknown line counts stay unknown, never zero, and a mismatch with GitHub's header shows **Partial data** or **Selected view**.
- A version bump changes all four places: `extension/manifest.json`, `package.json` and both `package-lock.json` entries.
- Default rules in `src/core.js`: does the README's list of what Other covers still match?

## Don't flag

- Formatting that Prettier owns; process rules about who merges or releases.

## Skip

- `tests/fixtures/` markup beyond confirming it is real GitHub markup; `package-lock.json` beyond the version entries.
