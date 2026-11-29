#!/usr/bin/env bash
# Sync this fork's skills/ tree with upstream pstack, then reapply the fork's
# Claude Code edits.
#
# skills/ is pstack's pstack/skills folder from github.com/cursor/plugins with
# the fork's own edits layered on top as patches/pstack/*.patch. Run this
# script to take a newer upstream: it never edits skills/ by hand.
#
# Steps:
#   1. Fetch one upstream commit (a shallow, blob-lazy fetch; no full clone).
#   2. Export its pstack/skills into a scratch directory.
#   3. Apply patches/pstack/*.patch there, in name order. A patch that no
#      longer applies stops the run before anything under skills/ changes.
#   4. Copy the entries listed in PRESERVE from the current skills/ over the
#      scratch tree.
#   5. Replace skills/ with the scratch tree, recording the upstream commit in
#      skills/.pstack-upstream. Files that upstream marks executable are made
#      executable, and in a git checkout are staged with that mode, because a
#      checkout with core.filemode=false would otherwise commit them without it.
#   6. Refresh the skills/ entries in docs/documentation-audiences.json, which
#      lists every Markdown file, so the doc audience check keeps passing.
#   7. Run bin/fm-install-skills.sh so new skills get linked.
#
# Re-running with the same upstream commit changes nothing.
#
# PRESERVE (kept from the current skills/, never taken from upstream):
#   stow                                    firstmate's own skill; upstream has none
#   poteto-mode/references/claude-code.md   the fork's Cursor-to-Claude-Code translation
#   poteto-mode/references/plan.md          the method agents/fm-planner.md follows
#
# Changing a fork edit: sync and commit, edit skills/ to the wanted result, run
# `git add -N` on any new file under skills/ (git diff leaves untracked files
# out), then save `git diff -- skills/...` as a new patch in patches/pstack with
# the next number (git diff writes the a/skills/... paths that -p1 needs).
# Edit PRESERVE paths directly and never put them in a patch: patches apply
# before the preserve copy.
#
# Usage: fm-sync-pstack.sh [--repo URL] [--no-install] [REF]
#   REF            upstream branch, tag or commit to sync (default: HEAD)
#   --repo URL     upstream git URL or path (default:
#                  https://github.com/cursor/plugins)
#   --no-install   skip step 7
set -euo pipefail

usage() { sed -n '/^# Usage:/,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; }
die() { printf 'fm-sync-pstack: %s\n' "$*" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRESERVE=(stow poteto-mode/references/claude-code.md poteto-mode/references/plan.md)
REPO=https://github.com/cursor/plugins
REF=HEAD
INSTALL=1

while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo) [ "$#" -ge 2 ] || { usage >&2; exit 2; }; REPO=$2; shift 2 ;;
    --no-install) INSTALL=0; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) usage >&2; exit 2 ;;
    *) REF=$1; shift ;;
  esac
done

[ -d "$ROOT/skills" ] || die "no skills/ directory under $ROOT"
FETCH_FROM=$REPO
[ ! -e "$REPO" ] || FETCH_FROM="$(cd "$(dirname "$REPO")" && pwd)/$(basename "$REPO")"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/fm-sync-pstack.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
UP="$TMP/upstream"
STAGE="$TMP/stage"

git init -q "$UP"
git -C "$UP" fetch -q --depth 1 --filter=blob:none "$FETCH_FROM" "$REF" 2>"$TMP/fetch.err" \
  || die "could not fetch '$REF' from $REPO: $(tail -n 1 "$TMP/fetch.err")"
SHA=$(git -C "$UP" rev-parse 'FETCH_HEAD^{commit}')

git -C "$UP" config core.autocrlf false
git init -q "$STAGE"
git -C "$STAGE" config core.autocrlf false
git -C "$UP" archive "$SHA" -- pstack/skills | tar -x -C "$TMP" \
  || die "$REPO at $SHA has no pstack/skills"
mv "$TMP/pstack/skills" "$STAGE/skills"
VERSION=$(git -C "$UP" show "$SHA:pstack/plugin.json" 2>/dev/null \
  | sed -n 's/^[[:space:]]*"version":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)

shopt -s nullglob
patches=("$ROOT"/patches/pstack/*.patch)
for p in "${patches[@]}"; do
  git -C "$STAGE" apply -p1 --whitespace=nowarn "$p" 2>"$TMP/apply.err" \
    || die "patches/pstack/$(basename "$p") no longer applies to upstream $SHA ($(tail -n 1 "$TMP/apply.err")). skills/ was not changed. Rework that patch against this upstream commit, or sync an older REF."
done

for rel in "${PRESERVE[@]}"; do
  [ -e "$ROOT/skills/$rel" ] || continue
  rm -rf "${STAGE:?}/skills/$rel"
  mkdir -p "$(dirname "$STAGE/skills/$rel")"
  cp -R "$ROOT/skills/$rel" "$STAGE/skills/$rel"
done

{
  printf 'repo=%s\n' "$REPO"
  printf 'commit=%s\n' "$SHA"
  printf 'version=%s\n' "${VERSION:-unknown}"
} > "$STAGE/skills/.pstack-upstream"

NEW="$ROOT/skills.pstack-new"
OLD="$ROOT/skills.pstack-old"
rm -rf "$NEW" "$OLD"
cp -R "$STAGE/skills" "$NEW"
mv "$ROOT/skills" "$OLD"
mv "$NEW" "$ROOT/skills"
rm -rf "$OLD"

git -C "$UP" ls-tree -r -z "$SHA" -- pstack/skills > "$TMP/tree"
while IFS=$'\t' read -r -d '' meta path; do
  rel=${path#pstack/}
  [[ $meta == 100755\ * && -f $ROOT/$rel ]] || continue
  chmod +x "$ROOT/$rel"
  if [ -e "$ROOT/.git" ]; then
    git -C "$ROOT" update-index --add --chmod=+x -- "$rel"
  fi
done < "$TMP/tree"

INVENTORY="$ROOT/docs/documentation-audiences.json"
if [ -f "$INVENTORY" ]; then
  (cd "$ROOT" && LC_ALL=C find skills -type f \( -name '*.md' -o -name '*.mdx' -o -name '*.rst' -o -name '*.txt' \) | LC_ALL=C sort) > "$TMP/skill-docs.txt"
  awk -v list="$TMP/skill-docs.txt" '
    { eol = ($0 ~ /\r$/) ? "\r" : ""; line = $0; sub(/\r$/, "", line) }
    function emit(   p) {
      if (emitted) return
      emitted = 1
      while ((getline p < list) > 0) {
        printf "    {%s\n      \"path\": \"%s\",%s\n      \"audience\": \"public-product\"%s\n    },%s\n", eol, p, eol, eol, eol
      }
    }
    held == 1 { held = 0; if (line ~ /^      "path": "skills\//) { skip = 2; emit(); next } print held_line; }
    skip > 0 { skip--; next }
    line ~ /^    \{$/ { held = 1; held_line = $0; next }
    { print }
  ' "$INVENTORY" > "$TMP/inventory.json"
  cat "$TMP/inventory.json" > "$INVENTORY"
fi

printf 'synced skills/ to upstream %s (pstack %s), %d patch(es) applied\n' "$SHA" "${VERSION:-unknown}" "${#patches[@]}"

if [ "$INSTALL" = 1 ] && [ -x "$ROOT/bin/fm-install-skills.sh" ]; then
  "$ROOT/bin/fm-install-skills.sh" || printf 'fm-sync-pstack: the installer reported conflicts; see its output above\n' >&2
fi
