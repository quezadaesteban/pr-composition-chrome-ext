#!/bin/bash
# Run the pre-merge checks for this branch's open PR, and on success stamp the
# PR description with a local-verification marker for the commit that was checked.
#
# Usage:
#   ./scripts/pr-verify.sh [--reviewed code-review,security-review] [--] <test command...>
#
#   ./scripts/pr-verify.sh --reviewed code-review,security-review -- npm test
#   ./scripts/pr-verify.sh --reviewed code-review,security-review -- bash -c 'npm test && npm run build'
#
# The test command is whatever proves this change (a suite, a filter, the full check).
# It is recorded verbatim in the stamp, so whoever reads the PR can see what ran.
# --reviewed lists the pre-PR reviews that ran on this commit (/code-review and
# /security-review in Claude Code, or your tool's closest equivalent). The script
# cannot check those: it records what you tell it, so only list what really ran.
#
# A PR that changes UI files (PR_VERIFY_UI below) and has no screenshots
# section gets a warning, not a failure: run scripts/pr-screenshots.sh.
#
# Lint runs here too, on what the PR changes. Override it with PR_VERIFY_LINT='<command>'.
#   prettier --check on the files the PR changes
#   always: git diff --check against the PR's base (whitespace errors, conflict markers)
#
# Why a stamp instead of CI: GitHub Actions minutes are a budget, and on a heavy
# day many PRs open. auto-merge-gate.yml reads the stamp and merges a PR
# labelled auto-merge only when the stamp names the PR's current head commit.
# Pushing anything afterwards (a Codex fix included) means running this again.
#
# The stamp is self-reported: the gate trusts it the way you'd trust a teammate
# saying "tests pass on abc1234". This script is on the gate's high-risk path
# list, so a PR that changes it never merges without a person.
set -euo pipefail

reviewed=''
while [ $# -gt 0 ]; do
    case "$1" in
        --reviewed)
            [ $# -ge 2 ] || { echo "pr-verify: --reviewed needs a value, e.g. --reviewed code-review,security-review" >&2; exit 2; }
            reviewed="$2"; shift 2 ;;
        --reviewed=*) reviewed="${1#--reviewed=}"; shift ;;
        --) shift; break ;;
        -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
        *) break ;;
    esac
done
if [ $# -eq 0 ]; then
    echo "pr-verify: give the test command to run, e.g. -- npm test" >&2
    exit 2
fi
test_cmd=("$@")

fail() { echo "pr-verify: $*" >&2; exit 1; }

command -v gh > /dev/null || fail "gh is required"
command -v jq > /dev/null || fail "jq is required"

cd "$(git rev-parse --show-toplevel)"
repo="${PR_VERIFY_REPO:-$(git remote get-url origin | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')}"
branch="$(git rev-parse --abbrev-ref HEAD)"
head_sha="$(git rev-parse HEAD)"

[ -z "$(git status --porcelain --untracked-files=no)" ] || fail "commit or stash your changes first: the stamp names a commit, so it must be what was tested"
# an untracked file is tested but is not in the commit the stamp names (ignored files are fine)
[ -z "$(git status --porcelain --untracked-files=normal | grep '^??' || true)" ] ||
    fail "untracked files would be tested but are not in the commit: add or remove them (git status)"

pr_json="$(gh api "repos/$repo/pulls?head=${repo%%/*}:$branch&state=open" --jq '.[0] // empty')"
[ -n "$pr_json" ] || fail "no open PR for $branch in $repo: open it first"
pr_number="$(jq -r '.number' <<< "$pr_json")"
pr_head="$(jq -r '.head.sha' <<< "$pr_json")"
pr_base="$(jq -r '.base.ref' <<< "$pr_json")"
[ "$pr_head" = "$head_sha" ] || fail "PR #$pr_number's head is ${pr_head:0:7}, this checkout is ${head_sha:0:7}: push (or pull) first"

# fetched on its own line so a failed request stops the run: inside a process
# substitution its failure would be lost, and an empty list would skip lint
files_out="$(gh api --paginate "repos/$repo/pulls/$pr_number/files" --jq '.[] | select(.status != "removed") | .filename')" ||
    fail "could not list PR #$pr_number's files: run this again"
changed_files=()
while IFS= read -r f; do if [ -n "$f" ]; then changed_files+=("$f"); fi; done <<< "$files_out"

# the PR's changed files whose path matches an extended regex, into picked[]
pick() {
    picked=()
    local f
    for f in "${changed_files[@]}"; do
        if [[ "$f" =~ $1 ]] && [ -f "$f" ]; then picked+=("$f"); fi
    done
}

echo "== pr-verify: PR #$pr_number at ${head_sha:0:7}"

echo "== tests: ${test_cmd[*]}"
"${test_cmd[@]}" || fail "tests failed: no stamp"
# the stamp says the commit passed, so the tested tree must still be the commit:
# a test command that rewrites tracked files, or an edit made while it ran, fails here
[ -z "$(git status --porcelain --untracked-files=no)" ] ||
    fail "tracked files changed while the tests ran, so what passed is not ${head_sha:0:7}: restore them (git status) and run this again"

# this repository's own lint, on what the PR changes; sets lint_desc
repo_lint() {
    lint_desc="prettier --check (${#changed_files[@]} changed files)"
    echo "== lint: $lint_desc"
    if [ ${#changed_files[@]} -gt 0 ]; then
        npx --no-install prettier --check --ignore-unknown "${changed_files[@]}" ||
            fail "prettier would change files: run npm run format, commit, push, and run this again"
    fi
}

if [ -n "${PR_VERIFY_LINT:-}" ]; then
    lint_desc="$PR_VERIFY_LINT"
    echo "== lint: $lint_desc"
    bash -c "$PR_VERIFY_LINT" || fail "lint failed: no stamp"
else
    repo_lint
fi
git fetch -q origin "$pr_base" || fail "could not fetch $pr_base to diff against: run this again"
merge_base="$(git merge-base FETCH_HEAD HEAD)" ||
    fail "no merge base with $pr_base (a shallow clone? git fetch --unshallow) : run this again"
echo "== lint: git diff --check ${merge_base:0:7}...${head_sha:0:7}"
git diff --check "$merge_base" HEAD || fail "the PR adds whitespace errors or conflict markers (above): fix them, commit, push, and run this again"
lint_desc="$lint_desc; git diff --check against $pr_base"

# whatever linted, the PR's files must still match the commit, staged edits included
if [ ${#changed_files[@]} -gt 0 ] && ! git diff HEAD --quiet -- "${changed_files[@]}"; then
    fail "files this PR changes differ from ${head_sha:0:7} after lint (reformatted, or edited meanwhile): commit them, push, and run this again"
fi
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "pr-verify: lint also changed files outside this PR; they are not part of it, restore them (git checkout -- <file>)" >&2
fi

# lint must not have left the commit behind
[ "$(git rev-parse HEAD)" = "$head_sha" ] || fail "HEAD moved during the run: run this again"
# an untracked file is tested but is not in the commit the stamp names (ignored files are fine)
[ -z "$(git status --porcelain --untracked-files=normal | grep '^??' || true)" ] ||
    fail "untracked files would be tested but are not in the commit: add or remove them (git status)"

stamp="$(jq -cn \
    --arg head "$head_sha" \
    --arg tests "${test_cmd[*]}" \
    --arg lint "$lint_desc" \
    --arg reviewed "$reviewed" \
    --arg by "$(git config user.name || echo unknown)" \
    --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{head: $head, tests: "pass", test_command: $tests, lint: "pass", lint_command: $lint,
      reviewed: ($reviewed | split(",") | map(select(length > 0))), by: $by, at: $at}')"
marker="<!-- local-verification:v1 $stamp -->"

# read the body again: it may have been edited while the tests ran
# a description saved from the web has CRLF line endings: work on LF
body="$(gh api "repos/$repo/pulls/$pr_number" --jq '.body // ""' | tr -d '\r')"
# one stamp per PR: replace the previous one, keep everything else in the body as written
body="$(printf '%s' "$body" | sed -E '/^<!-- local-verification:v1 .* -->$/d')"
# Claude Code cloud sessions edit PRs through a proxy that appends a
# "---" + "_Generated by [Claude Code](…)_" footer on every write, so each stamp
# from the cloud stacked another one. Drop every copy here: the proxy adds one
# back on a cloud write, and a local write restores the single one that was there
# (the pattern reaches awk through ENVIRON: -v would turn its \[ into [ in gawk)
footer_re='^_Generated by \[Claude Code\]\(https://claude\.ai/code[^)]*\)_$'
had_footer="$(printf '%s\n' "$body" | grep -E "$footer_re" | tail -n 1 || true)"
body="$(printf '%s\n' "$body" | FOOTER_RE="$footer_re" awk '
    { lines[NR] = $0 }
    END {
        for (i = 1; i <= NR; i++) {
            if (lines[i] ~ ENVIRON["FOOTER_RE"]) { drop[i] = 1; if (i > 1 && lines[i-1] == "---") drop[i-1] = 1 }
        }
        for (i = 1; i <= NR; i++) if (!drop[i]) print lines[i]
    }')"
body="$(printf '%s\n\n%s\n' "$body" "$marker")"
if [ -n "$had_footer" ] && [ "${CLAUDE_CODE_REMOTE:-}" != true ]; then
    body="$(printf '%s\n---\n%s\n' "$body" "$had_footer")"
fi

gh api -X PATCH "repos/$repo/pulls/$pr_number" -f body="$body" > /dev/null
echo "== stamped PR #$pr_number for ${head_sha:0:7} (base $pr_base)"

# the screenshots belong in the PR, not only in a chat: remind, never block (a
# change to these files is not always visible)
ui_re="${PR_VERIFY_UI:-^(src/(content|dom)\.js$|src/style\.css$|demo/)}"
ui_files="$(printf '%s\n' "${changed_files[@]+"${changed_files[@]}"}" | grep -E "$ui_re" | head -n 3 | paste -sd, - || true)"
if [ -n "$ui_files" ] && ! grep -qF '<!-- pr-screenshots:v1 start -->' <<< "$body"; then
    echo "pr-verify: this PR changes UI files ($ui_files) and has no screenshots: if it changes how something looks, run ./scripts/pr-screenshots.sh <images>" >&2
fi
