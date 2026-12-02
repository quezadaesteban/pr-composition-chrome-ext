<!-- gh pr create --body does NOT apply this template — agents and CLI users must read it and follow it. -->

## What changed & why

<!-- The problem or goal, and the shape of the change. Link the issue if there is one. -->

## How it was validated

<!-- Tests run, lint, UAT — whatever proves it works. "Not validated" is an answer too, if you say why. A UI change also gets a Screenshots section: where the repo has scripts/pr-screenshots.sh, ./scripts/pr-screenshots.sh <images> adds it above "What can you expect" (don't write it by hand). -->

## Review

<!-- If a second-model review ran before opening this PR (e.g. Codex), the verdict: which findings were real and fixed, which were dismissed and why. Delete this section if no pre-PR review ran. -->

## What can you expect from this PR

<!--
Always last, never skipped — including single-file fixes and test-only PRs.
Write for someone who will not read the diff: what is observably different once
this merges, from the point of view of whoever touches it (a reviewer, a person
using the product, a player, another service that calls this one).

- 2–5 bullets, each a concrete observable change — "the board now scrolls on a
  phone", not "refactored the board component".
- Say what does NOT change when the PR could be read as broader than it is —
  flags still off, no migration, existing data untouched.
- Name any manual step needed for it to take effect: run a migration, flip a
  feature flag, rebuild assets, ship a new app build.
- Behind a feature flag or dark-launched? Say so here.
- Test-only or internal PRs still get it: "nothing changes in the product; the
  suite now fails if X regresses" is a valid answer.
-->
