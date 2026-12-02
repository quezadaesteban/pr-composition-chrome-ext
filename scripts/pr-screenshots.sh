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
blobs=()
for f in "${images[@]}"; do
    # a symlink could point at any file the caller can read (a gh config, a
    # key) and publish it for good on the branch: take only regular files
    [ ! -L "$f" ] || fail "$f is a symlink: pass the image file itself"
    [ -f "$f" ] || fail "$f is not a file"
    case "$(printf '%s' "${f##*.}" | tr '[:upper:]' '[:lower:]')" in
        png|jpg|jpeg|gif|webp) ;;
        *) fail "$f: only png, jpg, gif and webp are shown inline" ;;
    esac
    name="$(basename -- "$f")"
    [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || fail "$name: use letters, digits, dots, dashes and underscores in file names"
    [ -n "${name%.*}" ] || fail "$name: the name before the extension is the caption, so it can't be empty"
    # the contents must be an image too, whatever the name or a link in a
    # parent directory says
    case "$(head -c 12 -- "$f" | od -An -tx1 | tr -d ' \n')" in
        89504e470d0a1a0a*|ffd8ff*|474946383[79]61*|52494646????????57454250) ;;
        *) fail "$f: its contents are not a png, jpg, gif or webp image" ;;
    esac
    size="$(wc -c < "$f")"  # macOS pads the count with spaces
    [ "$((size))" -le 10485760 ] || fail "$f is over 10 MB: resize it"
    # hash it once, here, and push that blob: the checks above read the path,
    # which could be swapped for a link before a later read. The blob can't,
    # so it gets the same checks again
    blob="$(git hash-object -w -- "$f")"
    case "$(git cat-file blob "$blob" | head -c 12 | od -An -tx1 | tr -d ' \n')" in
        89504e470d0a1a0a*|ffd8ff*|474946383[79]61*|52494646????????57454250) ;;
        *) fail "$f changed while it was read: run this again" ;;
    esac
    [ "$(git cat-file -s "$blob")" -le 10485760 ] || fail "$f changed while it was read: run this again"
    blobs+=("$blob")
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

# a description saved from the web comes back with CRLF line endings: work on LF
read_body() { gh api "repos/$repo/pulls/$pr_number" --jq '.body // ""' | tr -d '\r'; }
# a start marker without its end after it (missing, or an end that comes first)
# would make the removal below drop the rest of the description, stamp
# included. Markers count only as whole lines, the way this script writes them,
# so a description that quotes one in its prose is left alone.
markers_ok() {
    printf '%s\n' "$1" | awk '
        /^<!-- pr-screenshots:v1 start -->$/ { if (open) bad = 1; open = 1 }
        /^<!-- pr-screenshots:v1 end -->$/ { if (!open) bad = 1; open = 0 }
        END { exit (bad || open) }'
}
# checked before the push too: images pushed to the branch stay in its history,
# so a run that is going to stop must not publish them
pre="$(read_body)"  # its own line, so a failed read stops the run (set -e)
markers_ok "$pre" ||
    fail "PR #$pr_number's description has unpaired or out-of-order screenshot markers: fix them by hand, then run this again"

# commit the images on top of the pr-screenshots branch without touching the
# working tree or the current index: a private index file builds the new tree
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export GIT_INDEX_FILE="$tmp/index"
commit=''
for attempt in 1 2 3 4; do
    rm -f "$GIT_INDEX_FILE"
    parent=''
    # FETCH_HEAD, not a named ref: worktrees of one clone share refs, and a
    # concurrent run there could move or delete it under this one
    if git fetch -q "$remote" "refs/heads/$branch_name" 2> /dev/null; then
        parent="$(git rev-parse FETCH_HEAD)"
        git read-tree "$parent"
        git rm -r -q --cached --ignore-unmatch -- ":(top)pr-$pr_number" > /dev/null
    else
        git read-tree --empty
    fi
    for i in "${!images[@]}"; do
        git update-index --add --cacheinfo "100644,${blobs[$i]},pr-$pr_number/$(basename -- "${images[$i]}")"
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

# read again: the description may have changed while the images were pushed
body="$(read_body)"
markers_ok "$body" ||
    fail "PR #$pr_number's description has unpaired or out-of-order screenshot markers: fix them by hand, then run this again (the images are on $branch_name@${commit:0:7})"
# drop the previous section with the blank lines before it (the insert below
# writes its own), then put the new one before "What can you expect" (the PR
# template's last section), else before the pr-verify stamp, else at the end
body="$(printf '%s\n' "$body" | awk '
    /^<!-- pr-screenshots:v1 start -->$/ { blanks = 0; skip = 1 }
    skip { if (/^<!-- pr-screenshots:v1 end -->$/) skip = 0; next }
    /^$/ { if (printed) blanks++; next }
    { while (blanks > 0) { print ""; blanks-- } print; printed = 1 }
    END { while (blanks > 0) { print ""; blanks-- } }')"
# same footer handling as pr-verify.sh: the cloud proxy appends a
# "---" + "_Generated by [Claude Code](…)_" footer on every write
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
body="$(printf '%s\n' "$body" | SECTION="$section" awk '
    function emit() { if (!done) { if (NR > 1 && prev != "") print ""; print ENVIRON["SECTION"]; print ""; done = 1 } }
    /^## What can you expect from this PR/ { emit() }
    /^<!-- local-verification:v1 / { emit() }
    { print; prev = $0 }
    END { if (!done) { if (prev != "") print ""; print ENVIRON["SECTION"] } }')"
if [ -n "$had_footer" ] && [ "${CLAUDE_CODE_REMOTE:-}" != true ]; then
    body="$(printf '%s\n---\n%s\n' "$body" "$had_footer")"
fi

gh api -X PATCH "repos/$repo/pulls/$pr_number" -f body="$body" > /dev/null
echo "== PR #$pr_number shows ${#images[@]} screenshot(s) from $branch_name@${commit:0:7}"
