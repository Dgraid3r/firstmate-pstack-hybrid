# pstack hybrid setup

This fork combines firstmate with the pstack skill set (poteto-mode and the skills it routes to), adapted for Claude Code.
One clone gives you both.
Firstmate supervises and delegates.
Its workers, and any other Claude Code session on the machine, follow poteto-mode's playbooks.

## Requirements

- Git and [Claude Code](https://claude.com/claude-code).
- The pstack skills work on macOS, Linux and Windows.
- Firstmate itself runs on macOS and Linux only. On Windows, run firstmate inside WSL2 and do the whole setup there. The skills alone also install natively under Git Bash.
- Firstmate's own requirements are in the README's [Quick Start](../README.md#quick-start).

## Install

1. Clone the fork.

   ```sh
   git clone https://github.com/Dgraid3r/firstmate-pstack-hybrid.git firstmate
   cd firstmate
   ```

2. Preview the skill install, then run it.

   ```sh
   bin/fm-install-skills.sh --dry-run
   bin/fm-install-skills.sh
   ```

   This links every skill under `skills/` into `~/.claude/skills/`, and installs the agent types under `agents/` into `~/.claude/agents/`.
   A skill folder already there that is neither a link to this clone nor a copy the installer made is reported as a conflict and left alone.
   Add `--force` to move such folders into `~/.claude/skills/.pstack-backup-<time>/` and install in their place.
   Add `--copy` to install each skill as a copy instead of a link, and to switch existing links to this clone into copies.
   On a copy install, pass `--copy` on every later installer run, because a run without it links any skill that is missing.
   On macOS and Linux, a run without it also replaces each agent copy that is identical to this clone's file with a symlink, so a later pull changes that agent.
   Re-running is safe.
   Under Git Bash on Windows, the links are directory junctions. The script also repairs this clone's `.claude/skills` link to firstmate's internal skills, which a Windows checkout turns into a plain text file.
   Agent types are single files. On macOS and Linux they are symlinks. Under Git Bash on Windows they are copies, because a junction cannot link a file and a hard link would not survive `git pull`.
   With `--copy` they are copies on every platform, and an existing symlink to this clone's file is switched to a copy.
   A file already in `~/.claude/agents/` with the same content counts as installed. One with different content is a conflict, left alone unless you pass `--force`, which backs it up to `~/.claude/agents/.pstack-backup-<time>/`.

   The installer also copies [`templates/brief-include.pstack.md`](../templates/brief-include.pstack.md) to `brief-include.md` in the active home's config directory, creating it if needed.
   That directory is `FM_CONFIG_OVERRIDE` if set, else `config/` under `FM_HOME`, else this clone's `config/`.
   Firstmate appends that file to every ship and scout brief, as described in [Home brief include](configuration.md#home-brief-include-configbrief-includemd).
   That is how workers learn the pstack working style, without this fork editing `bin/fm-brief.sh`.
   `config/` is gitignored, so the file is per home and a `git pull` never changes it.
   Secondmate homes do not inherit it, so for each one, run this clone's installer with `FM_HOME=<secondmate home> bin/fm-install-skills.sh`, adding `--copy` on a copy install.
   Do not run the secondmate home's own copy of the script: it reports the skills linked to this clone as conflicts, and `--force` would repoint those machine-wide links at that home.
   On a copy install, that script run with `--copy` would overwrite the machine-wide copies with that home's skill versions.
   The same run installs `config/crew-dispatch.json`, described under [Worker types](#worker-types).
   Secondmate homes inherit that file from the primary home at each config convergence (a secondmate spawn, a bootstrap sweep or a `bin/fm-config-push.sh` run), so install it only in the primary home and never install or edit it per secondmate.
   The installer does not check which kind of home it runs in, so it writes the dispatch template into any home that lacks one.
   Run it with `FM_HOME` set to a secondmate home for the brief include only; the next config convergence replaces or removes a template written there.
   A conflict on that file in a secondmate home is expected and makes the run exit 1. Do not pass `--force` there, because that replaces the inherited file with the template until the next config convergence.
   An existing `config/brief-include.md` or `config/crew-dispatch.json` that differs is reported as a conflict and left alone, and `--force` backs it up to `config/.pstack-backup-<time>/` first.

3. Optionally choose models. In a Claude Code session, run `/setup-pstack`.
   It writes `~/.claude/pstack-models.md` and imports it from `~/.claude/CLAUDE.md`.
   Without it, the defaults in [`skills/poteto-mode/references/claude-code.md`](../skills/poteto-mode/references/claude-code.md) apply.

4. Start firstmate as the README's [Install and launch](../README.md#install-and-launch) section describes.

New Claude Code sessions pick up the skills. A session that was already open needs a restart.

## Use

- In any Claude Code session, type `/poteto-mode` to work in that style. It never turns itself on.
- Inside firstmate, a home whose `config/brief-include.md` holds the pstack template tells every ship and scout worker to follow the matching poteto-mode playbook whenever the skill is installed. The worker's delivery rules from firstmate still win, so no-mistakes or the PR path owns review and merging.
- [`skills/poteto-mode/references/claude-code.md`](../skills/poteto-mode/references/claude-code.md) is the Cursor-to-Claude-Code translation for pstack. It covers subagents, models, missing Cursor skills, delivery without Graphite, and which playbooks firstmate workers use.

## Worker types

Firstmate supervises on a strong model while each task runs on a cheaper one.
It does that through crew dispatch, not through agent types.
A crewmate is a full session that `fm-spawn.sh` launches with `--harness`, `--model` and `--effort`, so its tier is fixed at spawn.
Firstmate never launches the subagent types under [`agents/`](../agents).

The installer copies [`docs/examples/crew-dispatch.pstack.json`](examples/crew-dispatch.pstack.json) to `config/crew-dispatch.json`, as [Install](#install) step 2 describes, including the secondmate home rules.
The schema is in [Crew dispatch profiles](configuration.md#crew-dispatch-profiles-configcrew-dispatchjson).
The template sets these tiers:

| Work | Model, effort |
| --- | --- |
| Scout work: investigation, diagnosis, breaking a large ask into ordered chunks | opus, high |
| Ship work touching auth, encryption, data deletion, crisis handling or other safety-critical code | opus, high |
| Everything else | sonnet, medium |

The `why` of the template's safety rule tells firstmate to write the literal marker "safety-critical" in the brief's `## Firstmate spec`.
The pstack brief include then tells the worker to run interrogate on its own diff and fix proven findings before it reports.
[That include](../templates/brief-include.pstack.md) also sets the workers' other rules, such as limits on panels and nested subagents.
To change a tier, edit `config/crew-dispatch.json` in the primary home, then run `bin/fm-config-push.sh` to send it to live secondmate homes.
An edited file differs from the template, so later installer runs in the primary home report a conflict on it and exit 1.

### Agent types for use outside firstmate

[`agents/`](../agents) holds three Claude Code subagents, each pinned to a model and effort in its own frontmatter.
They are for your own Claude Code sessions outside firstmate, where you can ask for one by name:

| Type | Model, effort | Use |
| --- | --- | --- |
| `fm-planner` | opus, high | Read-only. Breaks a task into small, ordered, verifiable chunks, one PR each, and marks which are safety-critical. |
| `fm-builder` | sonnet, medium | Builds one routine chunk with poteto-mode's playbooks in a light form. |
| `fm-safety` | opus, high | Builds a safety-critical or security-sensitive chunk, with extra verification. |

To change a type's model or effort, edit its file under `agents/` in this clone and re-run the installer, which refreshes agent copies.
`/setup-pstack` still sets poteto-mode's own per-role models, which is separate from these types.

## Update

- `git pull` updates every installed skill that is a link into this clone.
  Skills installed with `--copy` do not change until you re-run `bin/fm-install-skills.sh --copy` after each landing or pull, which overwrites the copies to match this clone, edits included.
  The installer puts a `.pstack-installed` file in each copy it makes and records the copy's name in `~/.claude/skills/.pstack-skills.manifest`.
  A directory without both is a conflict, including one that replaced a copy.
- Run `bin/fm-install-skills.sh` again after a pull that adds new skills or agent types, or that adds or changes `templates/brief-include.pstack.md` or `docs/examples/crew-dispatch.pstack.json`.
  On a copy install, add `--copy` to this and every other installer run, or new skills are installed as links, and on macOS and Linux identical agent copies are replaced with symlinks.
  On Windows, and with `--copy` on any platform, it also refreshes agent copies that a pull made stale, but never overwrites an agent file you edited.
  The installer does not remove an `fm-mechanic.md` left in `~/.claude/agents/` by an earlier install; that type is gone, so delete the file.
- `config/brief-include.md` and `config/crew-dispatch.json` are not refreshed like an agent copy. After a template changes, even an unedited older file is a conflict and the run exits 1. In the primary home, `--force` backs it up and installs the new text, and also replaces any other conflicting skill or agent file. It also replaces an edited `config/crew-dispatch.json`, moving it to `config/.pstack-backup-<time>/`, so re-apply custom tiers from there. To refresh only one config file, rename that file and run the installer without `--force`. For each secondmate home, refresh only the brief include: rename its old `config/brief-include.md`, then run the installer as in Install step 2, without `--force`.
- To take upstream firstmate changes:

  ```sh
  git remote add upstream https://github.com/kunchenguid/firstmate.git
  git remote set-url --push upstream DISABLED
  git fetch upstream
  git merge upstream/main
  ```

  The second command makes accidental pushes to upstream impossible.

## Sync with upstream pstack

`skills/` is upstream's `pstack/skills` from [cursor/plugins](https://github.com/cursor/plugins) plus this fork's Claude Code edits, which live as patches in [`patches/pstack/`](../patches/pstack).
Do not hand-edit upstream skill files, because the next sync overwrites them.

```sh
bin/fm-sync-pstack.sh            # latest upstream
bin/fm-sync-pstack.sh <commit>   # a specific upstream commit, tag or branch
```

The script fetches that commit, applies the patches in name order, and replaces `skills/`.
It keeps `skills/stow`, `skills/poteto-mode/references/claude-code.md` and `skills/poteto-mode/references/plan.md`, which upstream does not have, and records the commit in `skills/.pstack-upstream`.
It makes the files that upstream marks executable executable here, and stages them with that mode so a Windows checkout commits it.
It also refreshes the `skills/` entries in `docs/documentation-audiences.json` and runs the installer, so new skills get linked.
It runs the installer without flags, so on a copy install new skills are links until you run `bin/fm-install-skills.sh --copy`.
On macOS and Linux that flagless run also replaces identical agent copies with symlinks, until the same `--copy` run switches them back.
A patch that no longer applies stops the run before `skills/` changes, and names the patch to rework.
Running it again on the same commit changes nothing.
Commit the result as one change.

Upstream already marks `how` and `why` as `disable-model-invocation`, so no patch carries that.
To change an edit:

1. Sync and commit the result.
2. Edit the files under `skills/`.
3. Run `git add -N <new files>` on any file you added under `skills/`, because `git diff` leaves untracked files out.
4. Save `git diff -- skills/...` as a new patch in `patches/pstack/`, numbered after the last one.

Edit `skills/stow`, `skills/poteto-mode/references/claude-code.md` and `skills/poteto-mode/references/plan.md` directly, and never put them in a patch.
Patches apply before the script copies those paths in, so a patch against one of them stops the sync.

## Improve the skills from worker lessons

Workers report lessons, and the captain's merge is the only way a skill change lands.

1. Capture: before its final done status, every ship and scout worker writes a `## Lessons` section, as [the brief include](../templates/brief-include.pstack.md) requires.
   A scout ends its `data/<task-id>/report.md` with that section.
   A ship worker writes it to `data/<task-id>/lessons.md`.
   Each entry gives the mistake, the evidence, and the skill or rule that would have prevented it, or the section says "none".
   Firstmate reads that section when the task closes.
   Workers never edit installed skills or agents, and never run `/reflect` or `/correct`, unless the Firstmate spec marks the task as the improvement pass.
2. Collect: firstmate files every lesson as a backlog item tagged `skill-lesson`.
   An improvement acts on a lesson class only once it has appeared at least twice.
3. Improve: when the captain says "run the improvement pass", firstmate sends one ship task against this fork, registered as a project under `projects/`.
   Its Firstmate spec marks the task as the improvement pass and includes the open lessons.
   The spec also allows skill edits in the task worktree, and the panels and subagents that the test step needs.
   The worker cannot invoke [`/correct`](../skills/correct/SKILL.md), so it reads that file and follows it over those lessons.
   It fixes each class at the strongest level available: a test or lint rule first, then the brief include, then skill text.
   Skill text fixes follow the "To change an edit" patch procedure under [Sync with upstream pstack](#sync-with-upstream-pstack), including its direct-edit exceptions, because the next sync overwrites other direct skill edits.
   In the task worktree, run that sync as `bin/fm-sync-pstack.sh --no-install <commit>`, where `<commit>` is the `commit=` value in `skills/.pstack-upstream`.
   The flag leaves the machine's installed skills and agents alone, and the pinned commit keeps upstream updates out of the improvement PR.
4. Test: in the same task the worker follows poteto-mode's [`playbooks/eval.md`](../skills/poteto-mode/playbooks/eval.md), a blind comparison of old and new skill text on 2 or 3 recorded briefs.
   A change that does not win or tie is dropped, and the eval result goes in the PR body.
5. Land: the task ships through no-mistakes with yolo off, so the captain approves every change.
   After the merge, `/updatefirstmate` fast-forwards the running home, which updates linked skills at once.
   Skills installed with `--copy` change only when you re-run `bin/fm-install-skills.sh --copy`.
   A changed brief include or a newly added skill also needs the follow-up in [Update](#update).
   For the brief include, rename the old `config/brief-include.md` and re-run the installer, in each secondmate home too.
   For a new skill, re-run the installer.
   On a copy install, add `--copy` to each of these runs.

Two guardrails apply:

- Skills installed as links change the moment a pull lands, so an update can reach a running worker mid-task.
  Install them with `--copy` instead, and a stray edit lands in a copy that the next install overwrites, not in this checkout.
- For publishing to this fork, see [Firstmate role](configuration.md#firstmate-role-configfirstmate-role).

## Uninstall

Delete the skill links in `~/.claude/skills/` and the `fm-*.md` agent files (plus `.pstack-agents.manifest`) in `~/.claude/agents/`.
On Windows the links are directory junctions. Remove each with `cmd /c rmdir <path>`, never `rm -rf`, which can delete the files the junction points to.
Skills installed with `--copy` are plain directories, so delete them normally, together with `.pstack-skills.manifest` in `~/.claude/skills/`.
In each home where you installed it, delete `config/brief-include.md`, or firstmate keeps appending it to new briefs. If you added your own rules to that file, remove only the pstack text.
Delete `config/crew-dispatch.json` in the primary home only, unless you have your own dispatch rules in it. Secondmate homes drop their inherited copy at the next config convergence.
