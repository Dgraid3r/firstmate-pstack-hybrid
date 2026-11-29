#!/usr/bin/env bash
# fm-sync-pstack.test.sh - bin/fm-sync-pstack.sh copies an upstream pstack
# skills tree over skills/, applies the fork's patches, keeps the preserved
# entries and upstream's executable bits, records the upstream commit, and
# converges on a re-run. Runs against a local fixture upstream and a throwaway
# repo layout, so there is no network access and the real skills/ is never
# touched.
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP=$(fm_test_tmproot fm-sync-pstack)
UP="$TMP/upstream"
REPO="$TMP/repo"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

git init -q "$UP"
mkdir -p "$UP/pstack/skills/alpha" "$UP/pstack/skills/poteto-mode/references"
printf '{\n  "version": "1.2.3"\n}\n' > "$UP/pstack/plugin.json"
printf '# Alpha\n\nAlpha body.\n' > "$UP/pstack/skills/alpha/SKILL.md"
printf 'upstream reference\n' > "$UP/pstack/skills/poteto-mode/references/claude-code.md"
printf '#!/bin/sh\n' > "$UP/pstack/skills/alpha/run.sh"
chmod +x "$UP/pstack/skills/alpha/run.sh"
git -C "$UP" add -A
git -C "$UP" update-index --chmod=+x pstack/skills/alpha/run.sh
git -C "$UP" commit -q -m one
FIRST=$(git -C "$UP" rev-parse HEAD)
git -C "$UP" tag -a v1 -m v1
mkdir -p "$UP/pstack/skills/beta"
printf '# Beta\n' > "$UP/pstack/skills/beta/SKILL.md"
git -C "$UP" add -A
git -C "$UP" commit -q -m two
SECOND=$(git -C "$UP" rev-parse HEAD)

mkdir -p "$REPO/bin" "$REPO/docs" "$REPO/patches/pstack" \
  "$REPO/skills/stow" "$REPO/skills/old-skill" "$REPO/skills/poteto-mode/references"
cp "$ROOT/bin/fm-sync-pstack.sh" "$REPO/bin/"
printf 'stow is ours\n' > "$REPO/skills/stow/SKILL.md"
printf 'gone upstream\n' > "$REPO/skills/old-skill/SKILL.md"
printf 'fork reference\n' > "$REPO/skills/poteto-mode/references/claude-code.md"
printf 'fork plan\n' > "$REPO/skills/poteto-mode/references/plan.md"
git init -q "$REPO"
git -C "$REPO" config core.filemode false
cat > "$REPO/docs/documentation-audiences.json" <<'EOF'
{
  "files": [
    {
      "path": "docs/keep.md",
      "audience": "operator-current"
    },
    {
      "path": "skills/old-skill/SKILL.md",
      "audience": "public-product"
    },
    {
      "path": "skills/stow/SKILL.md",
      "audience": "public-product"
    },
    {
      "path": "tests/keep.md",
      "audience": "maintainer-verification"
    }
  ]
}
EOF
cat > "$REPO/patches/pstack/0001-banner.patch" <<'EOF'
diff --git a/skills/alpha/SKILL.md b/skills/alpha/SKILL.md
--- a/skills/alpha/SKILL.md
+++ b/skills/alpha/SKILL.md
@@ -1,3 +1,5 @@
 # Alpha

+Fork banner.
+
 Alpha body.
EOF

sync() { bash "$REPO/bin/fm-sync-pstack.sh" --no-install --repo "file://$UP" "$@" 2>&1; }
tree_sum() { (cd "$REPO" && find skills docs -type f | LC_ALL=C sort | xargs cat | cksum); }

test_sync_applies_patches_and_preserves() {
  local out
  out=$(sync "$FIRST") || fail "sync failed: $out"
  assert_contains "$out" "upstream $FIRST" "reports the pinned commit"
  assert_contains "$(cat "$REPO/skills/alpha/SKILL.md")" "Fork banner." "patch applied"
  assert_equals "stow is ours" "$(cat "$REPO/skills/stow/SKILL.md")" "stow preserved"
  assert_equals "fork reference" "$(cat "$REPO/skills/poteto-mode/references/claude-code.md")" "claude-code.md preserved"
  assert_equals "fork plan" "$(cat "$REPO/skills/poteto-mode/references/plan.md")" "plan.md preserved"
  assert_contains "$(git -C "$REPO" ls-files -s skills/alpha/run.sh)" "100755 " "upstream executable bit staged"
  assert_absent "$REPO/skills/old-skill" "skill removed upstream is dropped"
  assert_absent "$REPO/skills/beta" "pinned ref excludes the later skill"
  assert_contains "$(cat "$REPO/skills/.pstack-upstream")" "commit=$FIRST" "upstream commit recorded"
  assert_contains "$(cat "$REPO/skills/.pstack-upstream")" "version=1.2.3" "plugin version recorded"
  assert_contains "$(cat "$REPO/docs/documentation-audiences.json")" '"path": "skills/alpha/SKILL.md"' "inventory lists new skill"
  assert_not_contains "$(cat "$REPO/docs/documentation-audiences.json")" "old-skill" "inventory drops removed skill"
  assert_contains "$(cat "$REPO/docs/documentation-audiences.json")" '"path": "docs/keep.md"' "inventory keeps other entries"
  assert_contains "$(cat "$REPO/docs/documentation-audiences.json")" '"path": "tests/keep.md"' "inventory keeps trailing entries"
}

test_rerun_is_idempotent_and_unpinned_takes_latest() {
  local before after
  sync "$FIRST" >/dev/null
  before=$(tree_sum)
  sync "$FIRST" >/dev/null
  after=$(tree_sum)
  assert_equals "$before" "$after" "same upstream commit changes nothing"
  sync >/dev/null
  assert_present "$REPO/skills/beta/SKILL.md" "default REF takes the newest upstream"
  assert_contains "$(cat "$REPO/skills/.pstack-upstream")" "commit=$SECOND" "newest commit recorded"
  before=$(tree_sum)
  sync >/dev/null
  assert_equals "$before" "$(tree_sum)" "second unpinned run changes nothing"
}

test_failing_patch_leaves_skills_untouched() {
  local before out
  sync "$FIRST" >/dev/null
  before=$(tree_sum)
  printf 'diff --git a/skills/alpha/SKILL.md b/skills/alpha/SKILL.md\n--- a/skills/alpha/SKILL.md\n+++ b/skills/alpha/SKILL.md\n@@ -1,1 +1,1 @@\n-# Nothing like this\n+# Changed\n' > "$REPO/patches/pstack/0002-stale.patch"
  if out=$(sync "$SECOND"); then fail "a patch that no longer applies must fail the sync"; fi
  assert_contains "$out" "0002-stale.patch no longer applies" "names the failing patch"
  assert_equals "$before" "$(tree_sum)" "skills/ and the inventory are untouched"
  assert_absent "$REPO/skills.pstack-new" "no staging directory left behind"
  rm -f "$REPO/patches/pstack/0002-stale.patch"
}

test_relative_repo_path() {
  local out
  out=$(cd "$TMP" && bash "$REPO/bin/fm-sync-pstack.sh" --no-install --repo upstream "$FIRST" 2>&1) \
    || fail "a relative --repo path failed: $out"
  assert_contains "$out" "upstream $FIRST" "syncs from a relative --repo path"
  assert_equals "repo=upstream" "$(head -n 1 "$REPO/skills/.pstack-upstream")" "pin records --repo as typed"
}

test_annotated_tag_records_commit() {
  local out
  out=$(sync v1) || fail "syncing an annotated tag failed: $out"
  assert_contains "$out" "upstream $FIRST" "reports the tagged commit"
  assert_contains "$(cat "$REPO/skills/.pstack-upstream")" "commit=$FIRST" "pin records the tagged commit"
}

test_bad_ref_fails_clearly() {
  local out
  if out=$(sync no-such-ref); then fail "an unknown REF must fail"; fi
  assert_contains "$out" "could not fetch 'no-such-ref'" "explains the fetch failure"
}

test_sync_applies_patches_and_preserves
test_rerun_is_idempotent_and_unpinned_takes_latest
test_failing_patch_leaves_skills_untouched
test_relative_repo_path
test_annotated_tag_records_commit
test_bad_ref_fails_clearly
pass "fm-sync-pstack: sync, preserve, idempotence and failure handling"
