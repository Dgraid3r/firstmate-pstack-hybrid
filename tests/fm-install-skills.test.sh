#!/usr/bin/env bash
# fm-install-skills.test.sh - bin/fm-install-skills.sh installs the agent
# types (agents/*.md) into a user-level agents directory with the same safety
# model as skills: --dry-run previews, a foreign file is a conflict, --force
# backs it up, and a re-run is a no-op. Runs against a throwaway copy of the
# installer and a tiny agents/ tree, so the real home directory is never touched.
# --copy also installs skills as copies: see the test_skill_copy_* cases.
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP=$(fm_test_tmproot fm-install-skills)
REPO="$TMP/repo"
mkdir -p "$REPO/bin" "$REPO/skills/demo" "$REPO/agents" "$REPO/templates" "$REPO/docs/examples"
cp "$ROOT/bin/fm-install-skills.sh" "$REPO/bin/"
printf '{"default":{"harness":"claude"}}\n' > "$REPO/docs/examples/crew-dispatch.pstack.json"
printf '# pstack working style\nbody\n' > "$REPO/templates/brief-include.pstack.md"
HOME_DIR="$TMP/home"
unset FM_CONFIG_OVERRIDE
printf 'skill\n' > "$REPO/skills/demo/SKILL.md"
mkdir -p "$REPO/skills/demo/scripts"
printf '#!/usr/bin/env bash\necho hi\n' > "$REPO/skills/demo/scripts/run.sh"
chmod +x "$REPO/skills/demo/scripts/run.sh"
printf 'planner v1\n' > "$REPO/agents/fm-a.md"
printf 'builder v1\n' > "$REPO/agents/fm-b.md"

# Each case gets fresh destinations; install <mode> runs the installer in
# "link" (default symlinks, only where the host can make them) or "copy" mode.
fresh() { rm -rf "$TMP/skills" "$TMP/agents" "$HOME_DIR"; mkdir -p "$TMP/skills" "$TMP/agents" "$HOME_DIR"; }
install() {  # <mode> [args...]
  local mode=$1; shift
  local extra=()
  [ "$mode" = copy ] && extra=(--copy)
  FM_HOME="$HOME_DIR" bash "$REPO/bin/fm-install-skills.sh" --dest "$TMP/skills" --agents-dest "$TMP/agents" "${extra[@]}" "$@" 2>&1
}

# Symlink mode needs a host where `ln -s` really links (Git Bash on Windows copies).
LINKS=1
ln -s "$REPO/agents/fm-a.md" "$TMP/probe" 2>/dev/null && [ -L "$TMP/probe" ] || LINKS=0
rm -f "$TMP/probe"
MODES=copy
[ "$LINKS" = 1 ] && MODES="copy link"
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) MODES=copy ;; esac

test_installs_and_is_idempotent() {
  local mode out
  for mode in $MODES; do
    fresh
    out=$(install "$mode")
    assert_contains "$out" "link     agent fm-a.md" "$mode: first run installs fm-a"
    assert_contains "$out" "installed 2, already installed 0, conflicts 0" "$mode: first run summary"
    assert_equals "planner v1" "$(cat "$TMP/agents/fm-a.md")" "$mode: installed content"
    [ "$mode" = link ] && { [ -L "$TMP/agents/fm-a.md" ] || fail "link mode did not symlink"; }
    out=$(install "$mode")
    assert_contains "$out" "installed 0, already installed 2, conflicts 0" "$mode: re-run is a no-op"
  done
  pass "installs agent types and re-running is a no-op"
}

test_dry_run_changes_nothing() {
  local mode out
  for mode in $MODES; do
    fresh
    out=$(install "$mode" --dry-run)
    assert_contains "$out" "link     agent fm-a.md" "$mode: dry run reports the install"
    assert_absent "$TMP/agents/fm-a.md" "$mode: dry run installed a file"
    assert_absent "$TMP/agents/.pstack-agents.manifest" "$mode: dry run wrote the manifest"
  done
  pass "--dry-run previews without installing"
}

test_conflict_then_force_backup() {
  local mode out code
  for mode in $MODES; do
    fresh
    printf 'mine\n' > "$TMP/agents/fm-a.md"
    code=0
    out=$(install "$mode") || code=$?
    expect_code 1 "$code" "$mode: conflict exit status"
    assert_contains "$out" "conflict agent fm-a.md" "$mode: conflict reported"
    assert_equals "mine" "$(cat "$TMP/agents/fm-a.md")" "$mode: conflicting file left alone"
    assert_contains "$out" "link     agent fm-b.md" "$mode: other agents still install"
    out=$(install "$mode" --force)
    assert_contains "$out" "replace  agent fm-a.md" "$mode: --force replaces"
    assert_equals "planner v1" "$(cat "$TMP/agents/fm-a.md")" "$mode: replaced content"
    assert_equals "mine" "$(cat "$TMP"/agents/.pstack-backup-*/fm-a.md)" "$mode: backup holds the old file"
  done
  pass "a foreign file is a conflict and --force backs it up"
}

test_identical_preexisting_copy_is_adopted() {
  local mode out
  for mode in $MODES; do
    fresh
    printf 'planner v1\n' > "$TMP/agents/fm-a.md"
    out=$(install "$mode")
    assert_not_contains "$out" "conflict agent" "$mode: identical file is not a conflict"
    [ "$mode" = link ] && { [ -L "$TMP/agents/fm-a.md" ] || fail "identical file not replaced by a link"; }
    out=$(install "$mode")
    assert_contains "$out" "already installed 2" "$mode: adopted file stays installed"
  done
  pass "an identical pre-existing file counts as installed"
}

test_stale_copy_refreshes_but_edited_copy_conflicts() {
  local out code
  fresh
  install copy >/dev/null
  printf 'planner v2\n' > "$REPO/agents/fm-a.md"
  out=$(install copy)
  assert_contains "$out" "refresh  agent fm-a.md" "stale copy is refreshed"
  assert_equals "planner v2" "$(cat "$TMP/agents/fm-a.md")" "refreshed content"
  printf 'my edit\n' > "$TMP/agents/fm-b.md"
  printf 'builder v2\n' > "$REPO/agents/fm-b.md"
  code=0
  out=$(install copy) || code=$?
  expect_code 1 "$code" "edited copy conflict status"
  assert_contains "$out" "conflict agent fm-b.md" "edited copy is a conflict"
  assert_equals "my edit" "$(cat "$TMP/agents/fm-b.md")" "edited copy left alone"
  pass "a stale copy refreshes and a user-edited copy is a conflict"
}

test_brief_include_copy_conflict_force_and_dry_run() {
  local out code inc="$HOME_DIR/config/brief-include.md"
  fresh
  out=$(install copy --dry-run)
  assert_contains "$out" "install  brief-include.md" "dry run reports the include"
  assert_absent "$inc" "dry run wrote the include"
  assert_absent "$HOME_DIR/config" "dry run created config/"
  out=$(install copy)
  assert_contains "$out" "install  brief-include.md" "absent include is installed"
  assert_equals "$(cat "$REPO/templates/brief-include.pstack.md")" "$(cat "$inc")" "installed include content"
  out=$(install copy)
  assert_not_contains "$out" "brief-include" "identical include is a silent no-op"
  printf 'mine\n' > "$inc"
  code=0
  out=$(install copy) || code=$?
  expect_code 1 "$code" "differing include conflict status"
  assert_contains "$out" "conflict brief-include.md" "differing include is a conflict"
  assert_equals "mine" "$(cat "$inc")" "differing include left alone"
  out=$(install copy --dry-run --force) || true
  assert_equals "mine" "$(cat "$inc")" "forced dry run changed the include"
  out=$(install copy --force)
  assert_contains "$out" "replace  brief-include.md" "--force replaces the include"
  assert_equals "mine" "$(cat "$HOME_DIR"/config/.pstack-backup-*/brief-include.md)" "backup holds the old include"
  assert_equals "$(cat "$REPO/templates/brief-include.pstack.md")" "$(cat "$inc")" "forced include content"
  pass "the brief include is copied, never overwritten, and --force backs it up"
}

test_crew_dispatch_copy_conflict_force_and_dry_run() {
  local out code cfg="$HOME_DIR/config/crew-dispatch.json"
  fresh
  out=$(install copy --dry-run)
  assert_contains "$out" "install  crew-dispatch.json" "dry run reports the dispatch template"
  assert_absent "$cfg" "dry run wrote crew-dispatch.json"
  out=$(install copy)
  assert_contains "$out" "install  crew-dispatch.json" "absent dispatch config is installed"
  assert_equals "$(cat "$REPO/docs/examples/crew-dispatch.pstack.json")" "$(cat "$cfg")" "installed dispatch content"
  out=$(install copy)
  assert_not_contains "$out" "crew-dispatch" "identical dispatch config is a silent no-op"
  printf '{"mine":true}\n' > "$cfg"
  code=0
  out=$(install copy) || code=$?
  expect_code 1 "$code" "differing dispatch config conflict status"
  assert_contains "$out" "conflict crew-dispatch.json" "differing dispatch config is a conflict"
  assert_equals '{"mine":true}' "$(cat "$cfg")" "differing dispatch config left alone"
  out=$(install copy --force)
  assert_contains "$out" "replace  crew-dispatch.json" "--force replaces the dispatch config"
  assert_equals '{"mine":true}' "$(cat "$HOME_DIR"/config/.pstack-backup-*/crew-dispatch.json)" "backup holds the old dispatch config"
  assert_equals "$(cat "$REPO/docs/examples/crew-dispatch.pstack.json")" "$(cat "$cfg")" "forced dispatch content"
  FM_CONFIG_OVERRIDE="$TMP/override" install copy >/dev/null
  assert_equals "$(cat "$REPO/docs/examples/crew-dispatch.pstack.json")" "$(cat "$TMP/override/crew-dispatch.json")" "FM_CONFIG_OVERRIDE selects the config dir"
  pass "the dispatch template is copied, never overwritten, and --force backs it up"
}

# A skill dir is a link when it resolves somewhere other than where it sits.
is_link_to_src() { [ "$(cd "$TMP/skills/demo" && pwd -P)" = "$(cd "$REPO/skills/demo" && pwd -P)" ]; }

test_skill_copy_fresh_install_keeps_exec_bit() {
  local out
  fresh
  out=$(install copy)
  assert_contains "$out" "copy     demo" "fresh copy install reported"
  is_link_to_src && fail "skill was linked, not copied"
  assert_equals "skill" "$(cat "$TMP/skills/demo/SKILL.md")" "copied skill content"
  [ -x "$TMP/skills/demo/scripts/run.sh" ] || fail "copy lost the exec bit"
  assert_present "$TMP/skills/.pstack-skills.manifest" "manifest written"
  out=$(install copy)
  assert_contains "$out" "already current 1" "re-run is a no-op"
  assert_not_contains "$out" "refresh" "unchanged copy is not refreshed"
  pass "--copy installs a skill as a copy that keeps exec bits"
}

test_skill_default_still_links() {
  local out
  fresh
  out=$(install link)
  assert_contains "$out" "link     demo" "default run links"
  is_link_to_src || fail "default mode did not link the skill"
  assert_absent "$TMP/skills/.pstack-skills.manifest" "default mode wrote a skill manifest"
  pass "without --copy skills are still links"
}

test_skill_link_switches_to_copy_and_source_survives() {
  local out
  fresh
  install link >/dev/null
  is_link_to_src || fail "setup: skill not linked"
  out=$(install copy)
  assert_contains "$out" "switched to a copy" "link switched to a copy"
  is_link_to_src && fail "still a link after the switch"
  assert_equals "skill" "$(cat "$TMP/skills/demo/SKILL.md")" "copied content"
  assert_equals "skill" "$(cat "$REPO/skills/demo/SKILL.md")" "source SKILL.md intact after the switch"
  [ -x "$REPO/skills/demo/scripts/run.sh" ] || fail "source script missing or not executable after the switch"
  pass "a link becomes a copy and the source skill is intact"
}

test_skill_copy_refreshes_edits_and_is_left_alone_without_copy() {
  local out
  fresh
  install copy >/dev/null
  printf 'stray edit\n' > "$TMP/skills/demo/SKILL.md"
  printf 'stray\n' > "$TMP/skills/demo/extra.txt"
  out=$(install link)
  assert_contains "$out" "installed copy, left as is" "default run reports the copy"
  assert_equals "stray edit" "$(cat "$TMP/skills/demo/SKILL.md")" "default run left the copy alone"
  out=$(install copy)
  assert_contains "$out" "refresh  demo" "edited copy is refreshed"
  assert_equals "skill" "$(cat "$TMP/skills/demo/SKILL.md")" "edit overwritten"
  assert_absent "$TMP/skills/demo/extra.txt" "stray file removed by the refresh"
  pass "an edited installed copy is overwritten on --copy and untouched otherwise"
}

test_skill_copy_refreshes_non_content_drift() {
  local out script="$TMP/skills/demo/scripts/run.sh"
  fresh
  install copy >/dev/null
  mkdir "$TMP/skills/demo/stray-dir"
  out=$(install copy)
  assert_contains "$out" "refresh  demo" "stray empty directory is detected"
  assert_absent "$TMP/skills/demo/stray-dir" "stray empty directory removed"
  chmod -x "$script"
  if [ ! -x "$script" ]; then
    out=$(install copy)
    assert_contains "$out" "refresh  demo" "lost exec bit is detected"
    [ -x "$script" ] || fail "exec bit not restored"
  fi
  if [ "$LINKS" = 1 ]; then
    ln -s SKILL.md "$TMP/skills/demo/stray-link"
    out=$(install copy)
    assert_contains "$out" "refresh  demo" "stray symlink is detected"
    assert_absent "$TMP/skills/demo/stray-link" "stray symlink removed"
  fi
  out=$(install copy)
  assert_contains "$out" "already current 1" "refreshed copy is current"
  pass "--copy refreshes drift in modes and non-regular entries"
}

test_skill_copy_replaced_dir_conflicts_and_force_backs_up() {
  local out code mode
  fresh
  install copy >/dev/null
  rm -rf "$TMP/skills/demo"
  mkdir -p "$TMP/skills/demo"
  printf 'mine\n' > "$TMP/skills/demo/SKILL.md"
  for mode in link copy; do
    code=0
    out=$(install "$mode") || code=$?
    expect_code 1 "$code" "$mode: replaced directory conflict status"
    assert_contains "$out" "conflict demo" "$mode: replaced directory is a conflict"
    assert_equals "mine" "$(cat "$TMP/skills/demo/SKILL.md")" "$mode: replaced directory left alone"
  done
  out=$(install copy --force)
  assert_contains "$out" "replace  demo" "--force replaces"
  assert_equals "mine" "$(cat "$TMP"/skills/.pstack-backup-*/demo/SKILL.md)" "backup holds the replaced directory"
  pass "a directory that replaced an installed copy is a conflict"
}

test_skill_manifest_drops_link_and_missing_entries() {
  local out manifest="$TMP/skills/.pstack-skills.manifest"
  fresh
  install copy >/dev/null
  assert_equals "demo" "$(cat "$manifest")" "manifest lists installed copy names"
  out=$(install link)
  assert_contains "$out" "already linked 0, copies left as is 1" "a left-alone copy is not counted as linked"
  rm -rf "$TMP/skills/demo"
  install link >/dev/null
  assert_equals "" "$(cat "$manifest")" "missing skill dropped from the manifest"
  printf 'demo\n' > "$manifest"
  out=$(install link)
  assert_contains "$out" "already linked 1, copies left as is 0" "link counted as linked"
  assert_equals "" "$(cat "$manifest")" "linked skill dropped from the manifest"
  pass "the skill manifest drops names found as links or missing"
}

test_skill_copy_foreign_dir_conflicts_and_force_backs_up() {
  local out code
  fresh
  mkdir -p "$TMP/skills/demo"
  printf 'mine\n' > "$TMP/skills/demo/SKILL.md"
  code=0
  out=$(install copy) || code=$?
  expect_code 1 "$code" "foreign directory conflict status"
  assert_contains "$out" "conflict demo" "foreign directory is a conflict"
  assert_equals "mine" "$(cat "$TMP/skills/demo/SKILL.md")" "foreign directory left alone"
  out=$(install copy --force)
  assert_contains "$out" "replace  demo" "--force replaces"
  assert_equals "mine" "$(cat "$TMP"/skills/.pstack-backup-*/demo/SKILL.md)" "backup holds the old directory"
  assert_equals "skill" "$(cat "$TMP/skills/demo/SKILL.md")" "forced copy content"
  pass "a directory the script did not install is a conflict and --force backs it up"
}

test_agent_link_switches_to_copy_and_source_survives() {
  local mode out code source
  for mode in $MODES; do
    [ "$mode" = link ] || continue
    fresh
    source=$(cat "$REPO/agents/fm-a.md")
    install link >/dev/null
    [ -L "$TMP/agents/fm-a.md" ] || fail "setup: agent not linked"
    install copy --dry-run >/dev/null
    [ -L "$TMP/agents/fm-a.md" ] || fail "dry run switched the agent link"
    code=0
    out=$(install copy) || code=$?
    expect_code 0 "$code" "--copy over a default install"
    assert_contains "$out" "copy     agent fm-a.md" "agent link switch reported"
    [ ! -L "$TMP/agents/fm-a.md" ] || fail "agent is still a link"
    assert_equals "$source" "$(cat "$TMP/agents/fm-a.md")" "copied agent content"
    assert_equals "$source" "$(cat "$REPO/agents/fm-a.md")" "source agent intact"
    out=$(install copy)
    assert_contains "$out" "installed 0, already installed 2, conflicts 0" "switched agents stay installed"
  done
  pass "--copy switches agent links to copies and leaves the sources intact"
}

test_skill_interrupted_copy_is_refreshed() {
  local out code failbin="$TMP/failbin" real_cp
  real_cp=$(command -v cp)
  mkdir -p "$failbin"
  # shellcheck disable=SC2016 # $1 and $@ belong to the generated stub.
  printf '#!/usr/bin/env bash\n[ "$1" != -a ] || exit 1\nexec "%s" "$@"\n' "$real_cp" > "$failbin/cp"
  chmod +x "$failbin/cp"
  fresh
  code=0
  out=$(PATH="$failbin:$PATH" install copy) || code=$?
  expect_code 1 "$code" "failed first copy exit status"
  out=$(install copy)
  assert_contains "$out" "refresh  demo" "interrupted first copy is refreshed"
  assert_equals "skill" "$(cat "$TMP/skills/demo/SKILL.md")" "first copy completed"
  printf 'stray edit\n' > "$TMP/skills/demo/SKILL.md"
  code=0
  out=$(PATH="$failbin:$PATH" install copy) || code=$?
  expect_code 1 "$code" "failed refresh exit status"
  assert_absent "$TMP/skills/demo/SKILL.md" "setup: refresh was not interrupted mid-copy"
  out=$(install copy)
  assert_contains "$out" "refresh  demo" "interrupted refresh is refreshed"
  assert_equals "skill" "$(cat "$TMP/skills/demo/SKILL.md")" "refresh completed"
  pass "an interrupted copy is refreshed by the next --copy run"
}

test_skill_copy_dry_run_changes_nothing() {
  local out
  fresh
  out=$(install copy --dry-run)
  assert_contains "$out" "copy     demo" "dry run reports the copy"
  assert_absent "$TMP/skills/demo" "dry run created the skill"
  assert_absent "$TMP/skills/.pstack-skills.manifest" "dry run wrote the manifest"
  install link >/dev/null
  install copy --dry-run >/dev/null
  is_link_to_src || fail "dry run switched the link"
  install copy >/dev/null
  printf 'stray edit\n' > "$TMP/skills/demo/SKILL.md"
  install copy --dry-run >/dev/null
  assert_equals "stray edit" "$(cat "$TMP/skills/demo/SKILL.md")" "dry run refreshed the copy"
  pass "--dry-run reports skill copy actions and changes nothing"
}

fm_test_run test_crew_dispatch_copy_conflict_force_and_dry_run test_brief_include_copy_conflict_force_and_dry_run \
  test_installs_and_is_idempotent test_dry_run_changes_nothing \
  test_conflict_then_force_backup test_identical_preexisting_copy_is_adopted \
  test_stale_copy_refreshes_but_edited_copy_conflicts \
  test_skill_copy_fresh_install_keeps_exec_bit test_skill_default_still_links \
  test_skill_link_switches_to_copy_and_source_survives \
  test_skill_copy_refreshes_edits_and_is_left_alone_without_copy \
  test_skill_copy_foreign_dir_conflicts_and_force_backs_up \
  test_skill_copy_refreshes_non_content_drift test_skill_copy_replaced_dir_conflicts_and_force_backs_up \
  test_skill_manifest_drops_link_and_missing_entries \
  test_agent_link_switches_to_copy_and_source_survives test_skill_interrupted_copy_is_refreshed \
  test_skill_copy_dry_run_changes_nothing
