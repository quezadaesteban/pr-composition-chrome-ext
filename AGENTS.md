# AGENTS.md: pr-composition-chrome-ext

PR Composition is a Manifest V3 Chrome extension that splits a GitHub pull request's lines into Changes and hidden categories, using only the page already loaded. Plain JavaScript: `src/core.js` (rules and counts), `src/dom.js`, `src/content.js`, `src/background.js`; bundled with esbuild (`scripts/build.mjs`), tested with `node:test` and jsdom. [README.md](README.md) says how it behaves. This repository is public.

## Rules

- No network requests, GitHub API, token, cookies, analytics or runtime dependencies. Store only category rules in `chrome.storage.local`.
- Don't add permissions or host patterns to `extension/manifest.json` (now `storage`, `webNavigation`, `scripting` and `https://github.com/*`) unless Esteban asks.
- Insert only extension-owned nodes; never move GitHub's.

## Checks

Node 22.16+. `npm ci --ignore-scripts`, then `npm run lint && npm run build && npm test` (the tests run against `dist/`, so build first). `npm run format` fixes formatting.

## Release

Only on Esteban's word. Bump the version in `extension/manifest.json`, `package.json` and both entries in `package-lock.json`; `npm run package`; commit and push; `gh release create v<version> pr-composition-v<version>.zip --target main` (README, Releasing).

## Workflow

- Work only from a GitHub issue; if there is none, open one first. The pull request says `Closes #N`.
- Esteban sets labels. The one exception: if the issue carries `auto-merge`, copy that label to the pull request, and nothing else; [auto-merge-gate.yml](.github/workflows/auto-merge-gate.yml) merges it once Codex and the pr-verify stamp are clean on the head. Without the label, Esteban merges.
- When the work is done, run in parallel: the checks above, `/code-review` and `/security-review` in Claude Code (in another tool, the closest workflow it has, such as a fresh-context subagent reviewing the diff for bugs, then one for security). Fix what they find, at most about 3 rounds, then open the pull request.
- Before calling a pull request ready, and again after every push, run `npm run build`, then `./scripts/pr-verify.sh --reviewed code-review,security-review -- npm test`: it stamps the head commit into the pull request's description. `--reviewed` lists only reviews that really ran (`/code-review` and `/security-review`, or your tool's closest equivalent).
- A change that shows (src/content.js, src/dom.js, src/style.css and demo/) puts screenshots in the pull request: `./scripts/pr-screenshots.sh desktop-light.png phone-dark.png` commits them to the `pr-screenshots` branch and writes a Screenshots section into the description, the file name as caption. Each run replaces the set, so run it again after a push that changes how it looks; `pr-verify.sh` warns when those files change without one. This repository is public, and so are the images, earlier runs' included (a new run does not take them down): capture the demo page (`npm run demo`) or a public pull request, never a private one.
- Codex then reviews it (a code review and a security review). On a pull request opened by nexlab-agents, `codex-review-for-agents.yml` asks again after every push, up to 3 rounds, then labels it `codex-review-cap`. Answer every finding with a fix or a reply. There is no CI: no workflow builds or tests a pull request, so the stamp says what ran. What a review checks is in [REVIEW.md](REVIEW.md).
