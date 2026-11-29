#!/usr/bin/env bash
# Link this repo's public skills (skills/<name>/) into a user-level skills
# directory, so every Claude Code session on the machine can use them: the
# primary firstmate, the workers it launches, and sessions outside firstmate.
# Links by default, so a `git pull` of this repo updates every installed skill
# with no reinstall. With --copy, skills are installed as plain copies instead,
# so a stray edit lands in a copy that the next install overwrites, not in this
# checkout, and a pull cannot change a skill under a running worker. It also
# installs the agent types (agents/*.md) into a user-level agents directory,
# described below.
#
# For each skills/<name>/ that has a SKILL.md:
#   - missing target          -> link it
#   - target already links here -> leave it (re-runs are no-ops)
#   - anything else at target  -> leave it and report a conflict; with --force,
#     move it to <dest>/.pstack-backup-<epoch>/<name> first, then link
# A conflict never blocks the other skills. Exit status is 0 when every skill
# is installed, 1 when any conflict or error remains, 2 on bad usage.
#
# With --copy the same per-skill rules apply with these differences:
#   - missing target          -> copy it
#   - target links here       -> switched to a copy; removing a junction never
#     touches the files it points to
#   - a copy this script installed (it holds a .pstack-installed marker and its
#     name is in <dest>/.pstack-skills.manifest) is refreshed to match the source
#     on every run, overwriting any edit made in it, and reported as "refresh"
#   - a directory without both was not installed by this script and is still a
#     conflict; --force backs it up first
# Without --copy, an installed copy is reported and left alone, and a missing
# skill is linked.
#
# Links are symlinks on macOS and Linux. Under Git Bash on Windows, `ln -s`
# silently copies, so directory junctions (mklink /J) are used instead; they
# need no administrator rights or Developer Mode.
#
# On Windows it also repairs this repo's own .claude/skills -> ../.agents/skills
# link, which a clone without symlink support checks out as a plain text file,
# hiding firstmate's internal skills from Claude Code. The file becomes a
# junction, marked skip-worktree and excluded locally so git status stays clean.
#
# Agent types (agents/<name>.md) are single files, so the same rules apply per
# file, with these differences:
#   - Unix: a file symlink, so `git pull` updates it with no reinstall.
#   - Windows (Git Bash) or --copy: a copy. Junctions cannot link files, and a
#     hard link would not survive `git pull`, which replaces files instead of
#     rewriting them in place. A re-run refreshes a copy that went stale. The
#     checksums of what this script installed are kept in
#     <agents-dest>/.pstack-agents.manifest, so a stale copy of an earlier
#     version (still matching the manifest) is refreshed, while a file the
#     user edited or wrote is a conflict.
#   - With --copy, a symlink to this repo's file is replaced by a copy.
#   - A pre-existing regular file with the same content as ours counts as
#     already installed: on Unix it is replaced by the symlink, as a copy it
#     is recorded in the manifest. No backup is needed, nothing is lost.
#   - A pre-existing file with different content is a conflict; --force moves
#     it to <agents-dest>/.pstack-backup-<epoch>/ first.
#
# It also copies templates/brief-include.pstack.md to <home>/config/brief-include.md
# and docs/examples/crew-dispatch.pstack.json to <home>/config/crew-dispatch.json
# when those files are missing (see "config files" below); the same conflict and
# --force rules apply.
#
# This is a manual setup utility, not a supervision script, so it does not
# call fm-guard.sh and never touches firstmate state.
#
# Usage: fm-install-skills.sh [--dest DIR] [--agents-dest DIR] [--copy] [--force] [--dry-run]
#   --dest DIR         install skills into DIR (default: ~/.claude/skills)
#   --agents-dest DIR  install agent types into DIR (default: ~/.claude/agents)
#   --copy             install skills and agent types as copies, not links
#                      (agent types are copies by default on Windows; skills never are)
#   --force            back up and replace conflicting skills, agent types, and config files
#   --dry-run          print what would change and change nothing
set -euo pipefail

usage() { sed -n '/^# Usage:/,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; }

DEST="$HOME/.claude/skills"
ADEST="$HOME/.claude/agents"
COPY=0
FORCE=0
DRY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dest) [ $# -ge 2 ] || { usage >&2; exit 2; }; DEST=$2; shift 2 ;;
    --agents-dest) [ $# -ge 2 ] || { usage >&2; exit 2; }; ADEST=$2; shift 2 ;;
    --copy) COPY=1; shift ;;
    --force) FORCE=1; shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

SRC_ROOT=$(cd "$(dirname "$0")/../skills" && pwd -P)

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) WINDOWS=1 ;;
  *) WINDOWS=0 ;;
esac
SKILL_COPY=$COPY   # only an explicit --copy copies skills; Windows still links them
[ "$WINDOWS" = 1 ] && COPY=1

# One spelling per path, so MSYS mount aliases (/tmp vs /c/Users/...) compare equal.
norm() {
  if [ "$WINDOWS" = 1 ]; then cygpath -w "$1" | tr '[:upper:]' '[:lower:]'; else printf '%s\n' "$1"; fi
}

# The normalized real path a link resolves to, or empty when the entry is not a link.
link_target() {
  local entry=$1
  if [ "$WINDOWS" = 1 ]; then
    [ -d "$entry" ] || return 0
    local real logical
    real=$(norm "$(cd "$entry" && pwd -P)")
    logical=$(norm "$(cd "$(dirname "$entry")" && pwd -P)/$(basename "$entry")")
    [ "$real" != "$logical" ] && printf '%s\n' "$real"
    return 0
  fi
  [ -L "$entry" ] && (cd "$entry" 2>/dev/null && pwd -P)
  return 0
}

make_link() {
  local src=$1 dst=$2
  if [ "$WINDOWS" = 1 ]; then
    MSYS2_ARG_CONV_EXCL="*" cmd /c mklink /J "$(cygpath -w "$dst")" "$(cygpath -w "$src")" >/dev/null
  else
    ln -s "$src" "$dst"
  fi
}

run() { if [ "$DRY" = 1 ]; then echo "  would: $*"; else "$@"; fi; }

REPO=$(cd "$SRC_ROOT/.." && pwd -P)
INTERNAL="$REPO/.claude/skills"
if [ "$WINDOWS" = 1 ] && [ -f "$INTERNAL" ] && [ "$(cat "$INTERNAL")" = "../.agents/skills" ]; then
  echo "repair   .claude/skills (link to .agents/skills)"
  run rm "$INTERNAL"
  run make_link "$REPO/.agents/skills" "$INTERNAL"
  run git -C "$REPO" update-index --skip-worktree .claude/skills
  # --git-path resolves info/exclude when .git is a pointer file (linked worktree).
  exclude=$(git -C "$REPO" rev-parse --git-path info/exclude)
  case $exclude in /* | [A-Za-z]:*) ;; *) exclude="$REPO/$exclude" ;; esac
  if ! grep -qx '.claude/skills/' "$exclude" 2>/dev/null; then
    if [ "$DRY" = 1 ]; then echo "  would: exclude .claude/skills/ locally"; else mkdir -p "$(dirname "$exclude")" && echo '.claude/skills/' >> "$exclude"; fi
  fi
fi

SHA_CMD=(sha256sum)
command -v sha256sum >/dev/null 2>&1 || SHA_CMD=(shasum -a 256)
sha() { "${SHA_CMD[@]}" "$1" | cut -d' ' -f1; }

[ "$DRY" = 1 ] || mkdir -p "$DEST"
BACKUP="$DEST/.pstack-backup-$(date +%s)"
SMANIFEST="$DEST/.pstack-skills.manifest"
MARKER=.pstack-installed
linked=0 kept=0 copies=0 conflicts=0

# tree_hash <dir> -> one checksum over every entry's path, type, executable bit,
# and file content or link target, leaving out the install marker.
tree_hash() {
  (cd "$1" && {
    find . -mindepth 1 ! -path "./$MARKER" -type f -exec "${SHA_CMD[@]}" {} +
    # shellcheck disable=SC2016 # $l expands in the child sh, not here.
    find . -mindepth 1 ! -path "./$MARKER" \( \
      -type d -exec printf 'dir %s\n' {} + -o \
      -type l -exec sh -c 'for l; do printf "link %s %s\n" "$(readlink "$l")" "$l"; done' sh {} + -o \
      -type f -perm -u+x -exec printf 'exec %s\n' {} + -o \
      ! -type f -exec printf 'other %s\n' {} + \)
  }) | LC_ALL=C sort | "${SHA_CMD[@]}" | cut -d' ' -f1
}

# skill_recorded <name> -> succeeds when the manifest lists <name>.
skill_recorded() { [ -f "$SMANIFEST" ] && grep -qxF -- "$1" "$SMANIFEST"; }

skill_manifest_set() {  # <name> add|remove
  [ "$DRY" = 1 ] && return 0
  [ "$2" = add ] || skill_recorded "$1" || return 0
  local tmp="$SMANIFEST.tmp"
  { if [ -f "$SMANIFEST" ]; then grep -vxF -- "$1" "$SMANIFEST" || true; fi; if [ "$2" = add ]; then printf '%s\n' "$1"; fi; } > "$tmp"
  mv "$tmp" "$SMANIFEST"
}

# remove_link <path>: delete a link. A junction is removed with rmdir, which
# never follows it; rm -rf through one could delete its target.
remove_link() {
  if [ "$WINDOWS" = 1 ]; then
    MSYS2_ARG_CONV_EXCL="*" cmd /c rmdir "$(cygpath -w "$1")" >/dev/null
  else
    rm "$1"
  fi
}

# copy_skill <name> <src> <dst>: make <dst> a fresh, recorded copy, keeping file
# modes.
copy_skill() {
  skill_manifest_set "$1" add
  if [ -n "$(link_target "$3")" ]; then remove_link "$3"; fi
  mkdir -p "$3"
  [ -f "$3/$MARKER" ] || : > "$3/$MARKER"
  find "$3" -mindepth 1 -maxdepth 1 ! -name "$MARKER" -exec rm -rf {} +
  cp -a "$2/." "$3/"
}

# place_skill <name> <src> <dst>: link, or copy and record it, per the mode.
place_skill() {
  if [ "$SKILL_COPY" = 1 ]; then
    run copy_skill "$1" "$2" "$3"
  else
    run make_link "$2" "$3"
    skill_manifest_set "$1" remove
  fi
}
verb='link'; [ "$SKILL_COPY" = 1 ] && verb='copy'

for dir in "$SRC_ROOT"/*/; do
  name=$(basename "$dir")
  [ -f "$dir/SKILL.md" ] || continue
  src="$SRC_ROOT/$name"
  dst="$DEST/$name"

  if [ ! -e "$dst" ] || [ -L "$dst" ] || [ -n "$(link_target "$dst")" ]; then
    skill_manifest_set "$name" remove
  fi

  if [ ! -e "$dst" ] && [ ! -L "$dst" ]; then
    echo "$verb     $name"
    place_skill "$name" "$src" "$dst"
    linked=$((linked + 1))
    continue
  fi

  if [ "$(link_target "$dst")" = "$(norm "$src")" ]; then
    if [ "$SKILL_COPY" = 1 ]; then
      echo "copy     $name (link to this repo switched to a copy)"
      place_skill "$name" "$src" "$dst"
      linked=$((linked + 1))
    else
      kept=$((kept + 1))
    fi
    continue
  fi

  if [ -z "$(link_target "$dst")" ] && [ -f "$dst/$MARKER" ] && skill_recorded "$name"; then
    if [ "$SKILL_COPY" = 0 ]; then
      echo "copy     $name is an installed copy, left as is (re-run with --copy to refresh it)"
      copies=$((copies + 1))
    elif [ "$(tree_hash "$dst")" = "$(tree_hash "$src")" ]; then
      kept=$((kept + 1))
    else
      echo "refresh  $name (installed copy overwritten to match the source)"
      place_skill "$name" "$src" "$dst"
      linked=$((linked + 1))
    fi
    continue
  fi

  if [ "$FORCE" = 1 ]; then
    echo "replace  $name (old copy kept in $BACKUP/$name)"
    run mkdir -p "$BACKUP"
    run mv "$dst" "$BACKUP/$name"
    place_skill "$name" "$src" "$dst"
    linked=$((linked + 1))
  else
    echo "conflict $name: $dst exists and was not installed by this script (use --force to back it up and replace it)"
    conflicts=$((conflicts + 1))
  fi
done

if [ "$SKILL_COPY" = 1 ]; then
  echo "copied $linked, already current $kept, conflicts $conflicts, into $DEST"
else
  echo "linked $linked, already linked $kept, copies left as is $copies, conflicts $conflicts, into $DEST"
fi

# --- agent types -------------------------------------------------------------

AGENTS_SRC="$REPO/agents"
MANIFEST="$ADEST/.pstack-agents.manifest"
ABACKUP="$ADEST/.pstack-backup-$(date +%s)"
alinked=0 akept=0 aconflicts=0

# manifest_get <name> -> the checksum recorded when this script installed <name>.
manifest_get() { if [ -f "$MANIFEST" ]; then awk -v n="$1" '$2 == n { print $1 }' "$MANIFEST"; fi; }

manifest_set() {  # <name> <checksum>
  [ "$DRY" = 1 ] && return 0
  local tmp="$MANIFEST.tmp"
  { if [ -f "$MANIFEST" ]; then awk -v n="$1" '$2 != n' "$MANIFEST"; fi; printf '%s %s\n' "$2" "$1"; } > "$tmp"
  mv "$tmp" "$MANIFEST"
}

place_agent() {  # <name> <source> <destination>
  if [ "$COPY" = 1 ]; then
    run cp -f "$2" "$3"
    [ "$DRY" = 1 ] || manifest_set "$1" "$(sha "$2")"
  else
    run ln -s "$2" "$3"
  fi
}

if [ -d "$AGENTS_SRC" ]; then
  [ "$DRY" = 1 ] || mkdir -p "$ADEST"
  for src in "$AGENTS_SRC"/*.md; do
    [ -f "$src" ] || continue
    name=$(basename "$src")
    dst="$ADEST/$name"

    if [ ! -e "$dst" ] && [ ! -L "$dst" ]; then
      echo "link     agent $name"
      place_agent "$name" "$src" "$dst"
      alinked=$((alinked + 1))
      continue
    fi

    if [ -L "$dst" ]; then
      if [ "$COPY" = 0 ] && [ "$(readlink "$dst")" = "$src" ]; then
        akept=$((akept + 1))
        continue
      fi
      if [ "$SKILL_COPY" = 1 ] && [ "$(readlink "$dst")" = "$src" ]; then
        echo "copy     agent $name (link to this repo switched to a copy)"
        run rm -f "$dst"
        place_agent "$name" "$src" "$dst"
        alinked=$((alinked + 1))
        continue
      fi
    elif [ -f "$dst" ]; then
      have=$(sha "$dst")
      if [ "$have" = "$(sha "$src")" ]; then
        if [ "$COPY" = 1 ]; then
          [ "$(manifest_get "$name")" = "$have" ] || { [ "$DRY" = 1 ] || manifest_set "$name" "$have"; }
          akept=$((akept + 1))
        else
          echo "link     agent $name (identical copy replaced by a link)"
          run rm -f "$dst"
          place_agent "$name" "$src" "$dst"
          alinked=$((alinked + 1))
        fi
        continue
      fi
      if [ "$COPY" = 1 ] && [ "$(manifest_get "$name")" = "$have" ]; then
        echo "refresh  agent $name (stale copy)"
        place_agent "$name" "$src" "$dst"
        alinked=$((alinked + 1))
        continue
      fi
    fi

    if [ "$FORCE" = 1 ]; then
      echo "replace  agent $name (old file kept in $ABACKUP/$name)"
      run mkdir -p "$ABACKUP"
      run mv "$dst" "$ABACKUP/$name"
      place_agent "$name" "$src" "$dst"
      alinked=$((alinked + 1))
    else
      echo "conflict agent $name: $dst exists and is not this repo's file (use --force to back it up and replace it)"
      aconflicts=$((aconflicts + 1))
    fi
  done
  echo "agents: installed $alinked, already installed $akept, conflicts $aconflicts, into $ADEST"
fi

# --- config files ------------------------------------------------------------
# Two templates become per-home config files, resolved the way fm-brief.sh
# resolves its config: FM_CONFIG_OVERRIDE, else $FM_HOME/config, else this repo's
# config/. templates/brief-include.pstack.md becomes brief-include.md, which
# fm-brief.sh appends to every ship and scout brief. docs/examples/
# crew-dispatch.pstack.json becomes crew-dispatch.json, which firstmate reads to
# pick each crewmate's harness, model and effort. Both files are gitignored. A
# secondmate home needs its own run for brief-include.md only, because it
# inherits crew-dispatch.json from the primary (bin/fm-config-inherit-lib.sh).
# This script does not check which kind of home it runs in, so it writes either
# template into any home that lacks the file. An existing file is never
# overwritten; one that differs is a conflict, and --force backs it up first.
CONFIG_DIR="${FM_CONFIG_OVERRIDE:-${FM_HOME:-$REPO}/config}"
cconflicts=0
install_config() {  # <template path relative to repo> <config file name>
  local src="$REPO/$1" name=$2 dst="$CONFIG_DIR/$2" backup
  if [ ! -e "$dst" ] && [ ! -L "$dst" ]; then
    echo "install  $name into $CONFIG_DIR"
    run mkdir -p "$CONFIG_DIR"
    run cp -f "$src" "$dst"
  elif [ -f "$dst" ] && [ ! -L "$dst" ] && [ "$(sha "$dst")" = "$(sha "$src")" ]; then
    :
  elif [ "$FORCE" = 1 ]; then
    backup="$CONFIG_DIR/.pstack-backup-$(date +%s)"
    echo "replace  $name (old file kept in $backup/$name)"
    run mkdir -p "$backup"
    run mv "$dst" "$backup/$name"
    run cp -f "$src" "$dst"
  else
    echo "conflict $name: $dst exists and differs from $1 (use --force to back it up and replace it)"
    cconflicts=1
  fi
}
install_config templates/brief-include.pstack.md brief-include.md
install_config docs/examples/crew-dispatch.pstack.json crew-dispatch.json

[ "$conflicts" = 0 ] && [ "$aconflicts" = 0 ] && [ "$cconflicts" = 0 ]
