#!/bin/bash
# Put screenshots in this branch's open PR, so the PR description is the one
# place that shows what changed, how it was checked and how it looks.
#
# Usage:
#   ./scripts/pr-screenshots.sh [--pr N] <image>...
#
#   ./scripts/pr-screenshots.sh desktop-light.png desktop-dark.png phone-light.png phone-dark.png
#
# Each run replaces the PR's screenshots with the ones given: after a push that
# changes how something looks, run it again with the new set. The file name,
# without its extension, is the caption, so name them for what they show
# (desktop-light, phone-dark-menu-open, before-desktop-light).
#
# The images are committed to the pr-screenshots branch, under pr-<N>/, never
# to the PR's own branch, so main stays free of binaries. Links point at that
# commit, so an older description still shows the images it was written with.
# The PR description gets a "Screenshots" section between pr-screenshots:v1
# markers; everything else in it, the local-verification stamp included, is
# left as written.
set -euo pipefail

pr_number=''
while [ $# -gt 0 ]; do
    case "$1" in
        --pr)
            [ $# -ge 2 ] || { echo "pr-screenshots: --pr needs a number" >&2; exit 2; }
            pr_number="$2"; shift 2 ;;
        --pr=*) pr_number="${1#--pr=}"; shift ;;
        --) shift; break ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) break ;;
    esac
done
[ $# -gt 0 ] || { echo "pr-screenshots: give the images, e.g. desktop-light.png phone-dark.png" >&2; exit 2; }

fail() { echo "pr-screenshots: $*" >&2; exit 1; }

command -v gh > /dev/null || fail "gh is required"
command -v jq > /dev/null || fail "jq is required"

images=("$@")
for f in "${images[@]}"; do
    [ -f "$f" ] || fail "$f is not a file"
    case "$(printf '%s' "${f##*.}" | tr '[:upper:]' '[:lower:]')" in
        png|jpg|jpeg|gif|webp) ;;
        *) fail "$f: only png, jpg, gif and webp are shown inline" ;;
    esac
    name="$(basename -- "$f")"
    [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || fail "$name: use letters, digits, dots, dashes and underscores in file names"
    size="$(wc -c < "$f")"  # macOS pads the count with spaces
    [ "$((size))" -le 10485760 ] || fail "$f is over 10 MB: resize it"
done
dupe="$(for f in "${images[@]}"; do basename -- "$f"; done | sort | uniq -d | head -n 1)"
[ -z "$dupe" ] || fail "two images are named $dupe"

repo="${PR_SCREENSHOTS_REPO:-$(git remote get-url origin | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')}"
remote="${PR_SCREENSHOTS_REMOTE:-origin}"
branch_name=pr-screenshots

if [ -z "$pr_number" ]; then
    branch="$(git rev-parse --abbrev-ref HEAD)"
    pr_number="$(gh api "repos/$repo/pulls?head=${repo%%/*}:$branch&state=open" --jq '.[0].number // empty')"
    [ -n "$pr_number" ] || fail "no open PR for $branch in $repo: open it first, or pass --pr N"
fi
[[ "$pr_number" =~ ^[0-9]+$ ]] || fail "--pr takes a PR number"
head_sha="$(gh api "repos/$repo/pulls/$pr_number" --jq '.head.sha')"

# commit the images on top of the pr-screenshots branch without touching the
# working tree or the current index: a private index file builds the new tree
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export GIT_INDEX_FILE="$tmp/index"
commit=''
for attempt in 1 2 3 4; do
    rm -f "$GIT_INDEX_FILE"
    parent=''
    if git fetch -q "$remote" "+refs/heads/$branch_name:refs/pr-screenshots/tip" 2> /dev/null; then
        parent="$(git rev-parse refs/pr-screenshots/tip)"
        git read-tree "$parent"
        git rm -r -q --cached --ignore-unmatch -- ":(top)pr-$pr_number" > /dev/null
    else
        git read-tree --empty
    fi
    for f in "${images[@]}"; do
        blob="$(git hash-object -w -- "$f")"
        git update-index --add --cacheinfo "100644,$blob,pr-$pr_number/$(basename -- "$f")"
    done
    tree="$(git write-tree)"
    msg="Screenshots for PR #$pr_number at ${head_sha:0:7}"
    if [ -n "$parent" ]; then
        commit="$(git commit-tree "$tree" -p "$parent" -m "$msg")"
    else
        commit="$(git commit-tree "$tree" -m "$msg")"
    fi
    # another PR's run may have pushed in between: fetch its commit and rebuild on it
    if git push -q "$remote" "$commit:refs/heads/$branch_name" 2> "$tmp/push.err"; then
        break
    fi
    commit=''
    [ "$attempt" -lt 4 ] && sleep $((attempt * 2))
done
unset GIT_INDEX_FILE
git update-ref -d refs/pr-screenshots/tip 2> /dev/null || true
[ -n "$commit" ] || fail "could not push to $branch_name: $(tail -n 3 "$tmp/push.err")"

# two images to a row; the caption is the file name without its extension
cells=()
for f in "${images[@]}"; do
    name="$(basename -- "$f")"
    url="https://github.com/$repo/blob/$commit/pr-$pr_number/$name?raw=1"
    cells+=("<td valign=\"top\"><b>${name%.*}</b><br><img src=\"$url\" alt=\"${name%.*}\"></td>")
done
table='<table>'
for ((i = 0; i < ${#cells[@]}; i += 2)); do
    table+="<tr>${cells[$i]}${cells[$((i + 1))]:-}</tr>"
done
table+='</table>'
section="<!-- pr-screenshots:v1 start -->
## Screenshots

At \`${head_sha:0:7}\`. Set by \`scripts/pr-screenshots.sh\`: running it again replaces this section.

$table
<!-- pr-screenshots:v1 end -->"

body="$(gh api "repos/$repo/pulls/$pr_number" --jq '.body // ""')"
# a start marker without its end after it (missing, or an end that comes first)
# would make the removal below drop the rest of the description, stamp
# included: stop and let a person fix the markers
# (markers count only as whole lines, the way this script writes them, so a
# description that quotes one in its prose is left alone)
printf '%s\n' "$body" | awk '
    /^<!-- pr-screenshots:v1 start -->\r?$/ { if (open) bad = 1; open = 1 }
    /^<!-- pr-screenshots:v1 end -->\r?$/ { if (!open) bad = 1; open = 0 }
    END { exit (bad || open) }' ||
    fail "PR #$pr_number's description has unpaired or out-of-order screenshot markers: fix them by hand, then run this again (the images are on $branch_name@${commit:0:7})"
# drop the previous section, then put the new one before the pr-verify stamp,
# else at the end
body="$(printf '%s\n' "$body" | awk '
    /^<!-- pr-screenshots:v1 start -->\r?$/ { skip = 1 }
    !skip { print }
    /^<!-- pr-screenshots:v1 end -->\r?$/ { skip = 0 }')"
# same footer handling as pr-verify.sh: the cloud proxy appends a
# "---" + "_Generated by [Claude Code](…)_" footer on every write
footer_re='^_Generated by \[Claude Code\]\(https://claude\.ai/code[^)]*\)_$'
had_footer="$(printf '%s\n' "$body" | grep -E "$footer_re" | tail -n 1 || true)"
body="$(printf '%s\n' "$body" | awk -v re="$footer_re" '
    { lines[NR] = $0 }
    END {
        for (i = 1; i <= NR; i++) {
            if (lines[i] ~ re) { drop[i] = 1; if (i > 1 && lines[i-1] == "---") drop[i-1] = 1 }
        }
        for (i = 1; i <= NR; i++) if (!drop[i]) print lines[i]
    }')"
body="$(printf '%s\n' "$body" | SECTION="$section" awk '
    function emit() { if (!done) { print ENVIRON["SECTION"]; print ""; done = 1 } }
    /<!-- local-verification:v1 / { emit() }
    { print }
    END { if (!done) { print ""; print ENVIRON["SECTION"] } }')"
if [ -n "$had_footer" ] && [ "${CLAUDE_CODE_REMOTE:-}" != true ]; then
    body="$(printf '%s\n---\n%s\n' "$body" "$had_footer")"
fi

gh api -X PATCH "repos/$repo/pulls/$pr_number" -f body="$body" > /dev/null
echo "== PR #$pr_number shows ${#images[@]} screenshot(s) from $branch_name@${commit:0:7}"
