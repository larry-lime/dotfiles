---
name: henry-worktrees
description: How Lawrence lays out and uses git worktrees for the Henry repo at ~/HenryLabs/henry — 24 persistent Greek-letter slots (alpha..omega) for primary project work and checking out teammates' PRs, moving a running Claude session into a slot when coding starts (`wt move-claude`, prefix+M), base checkouts (dev, main), and disposable Claude Code temp worktrees (.claude/worktrees/*) cleaned up with `wt gc`. Use whenever work involves the Henry repo's worktrees: starting code work, a blocked Edit/Write outside a slot, picking or freeing a slot, checking out a PR or teammate branch, "which worktree", "clean up worktrees", "wt", "wt gc", a slot showing "no PR", or deciding where a Claude session or subagent should do its work.
---

# Henry worktrees

Everything lives under `~/HenryLabs/henry/`, one git repo with many worktrees. `dev/` holds the actual clone (`.git`); every other directory is a linked worktree. Each worktree has exactly one of three roles, decided by its **path**:

| Kind | Path | Lifetime | Who uses it |
| --- | --- | --- | --- |
| **slot** | `henry/<greek letter>` — alpha … omega (24) | permanent; never delete | Lawrence's primary project work, checking out teammates' PRs |
| **base** | `henry/dev`, `henry/main` | permanent, stay on their branch | reading/running the current branch |
| **temp** | `*/.claude/worktrees/*`, or any tmp dir (`/private/tmp`, `/var/folders`) | disposable | subagents (`isolation: "worktree"`), batch jobs, and Claude sessions only when Lawrence asks for a temp worktree |

Never create other kinds of worktree directories (no new names next to the slots, no `foo-checkout` copies).

## The slot rule

**A slot is on a branch only while that branch has an open PR or draft PR (or is part of an open `gh stack`).** Otherwise it sits idle: detached HEAD at `origin/dev`.

- `wt ls` (or the cmd+t picker) shows each slot as `α alpha  <branch>  #<PR>`, `idle`, or a red **no PR**. A brand-new branch is "no PR" until its first commit; open a draft PR right after that commit (GitHub refuses a PR with no commits). Anywhere else, red means the rule is broken. Don't silently fix it: ask whether to open a (draft) PR for the branch or free the slot.
- A PR by someone else shows `@author`. Those are teammate checkouts for review/testing — don't commit or push to a teammate's branch unless asked.

### Picking a slot

Every tool claims slots the same way, through `linav claim <ticket|branch> [--pr N]`. It prints the slot path and takes, in order: the worktree already on that branch, the slot holding the branch's Linear project, else the first idle slot. It tags the slot (with the project, or the issue/branch when there is no project), switches it to the branch (local, `origin/<branch>`, the PR, or new from `origin/dev`), and runs `bun install` when `bun.lock` changed. A ticket key (`ENG-123`) resolves to its Linear `gitBranchName`.

- From a running Claude session: `wt move-claude <ticket|branch>` (below).
- For Lawrence to look at a PR: `wt open <branch> <pr#>` claims and opens the slot's tmux session.
- Never pick a slot by hand with `git switch` in an idle slot: it skips the tag, so the picker can't tell the slot is taken.

Copy any `.env.local` files the task needs from `henry/main`. Open a draft PR early (`gh pr create --draft`, or `gh stack submit` for a stack) so the slot satisfies the rule. `gh stack` state is per-worktree; resume an existing stack in a slot with `gh stack checkout <stack#>`.

If `git switch`/`gh pr checkout` says the branch is already checked out elsewhere, `git worktree list | grep <branch>` shows where — work there instead of forcing.

### Freeing a slot

Automatic: whenever cmd+l (linav) or cmd+t (wt) opens, every slot that is clean, has no Claude running, has no open PR left in its project and whose branch's PR merged or closed goes back to idle (detached at `origin/dev`, tag removed, idle tmux session closed). A branch that never had a PR is new work and stays. Log: `~/.cache/linav/free.log`; preview: `linav free --dry-run`.

By hand, when Lawrence says to drop the work:

```sh
cd ~/HenryLabs/henry/<slot>
git status --porcelain                 # must be empty — otherwise stop and ask
git fetch origin && git switch --detach origin/dev
```

The branch stays local; nothing is lost. **Never** `reset --hard`, `clean -fdx`, or delete a slot directory without explicit approval. In the picker, ⌫ on an empty query detaches the selected worktree.

## Where Claude does work: explore, then move into a slot

1. **Explore without a worktree.** Sessions start in `~/HenryLabs/henry` (prefix+t, "💻 Henry Terminal"): questions, logs, reading code, planning. Nothing is claimed; most sessions end here.
2. **Move into a slot when code is about to be written.** Pick the ticket first (henry-linear: a ticket in a started project Lawrence leads), say "moving to a slot on `<branch>`", then run with the Bash tool:

   ```sh
   wt move-claude ENG-123        # or a branch: wt move-claude lawrence/eng-123-slug
   ```

   It claims a slot (`linav claim`), prints `<slot> ← <branch>`, and once your turn ends resumes this conversation in the slot as a fork (`claude --resume <id> --fork-session`, with a note saying where you are now), then closes the old pane. **End your turn right after it** with one line saying where the work continues. Don't edit anything before the move. If Lawrence is watching the old window his screen follows; if not, the new window is flagged done and his screen stays put (prefix+J jumps to it). Lawrence does the same by hand with prefix+M.
3. **Work in the slot.** Open a draft PR right after the first commit. Copy `.env.local` files from `henry/main` if the task needs them.
4. **Freeing is automatic** once the PR merges or closes (see above).

- A **PreToolUse hook** (`~/.local/bin/claude-slot-guard`) blocks Edit/Write/NotebookEdit anywhere under `~/HenryLabs/henry` except a slot or `*/.claude/worktrees/*`. When it fires, move with `wt move-claude` instead of working around it.
- **Temp worktree instead** only when Lawrence asks for one: `claude --worktree <name>` or EnterWorktree; rename `worktree-<name>` to `lawrence/<ticket>-<slug>` before pushing.
- **Subagents and batch work** (build agents, `/self-heal-methods`, `/build-discovery-methods`, …) always use `isolation: "worktree"` or `mktemp -d`: never a slot, never `dev`/`main`.
- Say which worktree you're using when you start.

## Temp worktree cleanup — `wt gc`

`wt gc` checks every temp worktree and removes the ones that are safe:

| State | Default | With flag |
| --- | --- | --- |
| clean, nothing unpushed, no open PR | **removed** | — |
| branch has an open PR | kept | `--all` removes |
| uncommitted changes / unpushed commits / locked / git activity in the last 2h | kept | `--force` removes |
| open in a tmux pane, a running process's cwd, or your current dir | kept | never removed |

It refreshes open PRs from GitHub first, asks before removing (`-y` skips), kills tmux sessions rooted there, and runs `git worktree prune`. Branches are kept, except leftover `worktree-*` branches with nothing unpushed. `--dry-run` / `-n` shows the plan only.

Claude Code locks a worktree while a session is using it, so `locked` usually means "someone is in there" — don't `--force` past a lock without asking.

When asked to clean up: run `wt gc --dry-run`, show the result, then `wt gc -y` once Lawrence agrees. Only use `--all`/`--force` when he asks for them by name.

## Starting work from Linear — `linav` (cmd+l)

Ghostty cmd+l → tmux prefix+O → `linav`. **A slot holds one Linear project; the branch inside it is one of the project's issues.**

- Enter on a project: jump to its slot, or claim the first idle slot, tag it with the project and put it on the top branch of the project's most recent stack (`.git/gh-stack` order, else the open PRs' base→head chain); `origin/dev` if the project has no branches yet. The tmux session is named `<glyph> <project name>`.
- Tab/→ on a project lists its issues; Enter on an issue switches the project's slot to that issue's branch. It never switches a slot with uncommitted changes.
- The tag is a file in the slot's git dir (`.git/worktrees/<slot>/linav-project`), not in the repo. A slot already on one of a project's branches is adopted on first use.
- Tagged slots free themselves when the picker opens: no open PR left in the project, the branch's PR merged/closed, clean, no Claude running → detached at `origin/dev`, tag removed, idle session closed. Log: `~/.cache/linav/free.log`; preview with `linav free --dry-run`.
- `linav claim` and `wt move-claude` tag the same way, so the picker always knows which slots are taken.

## The `wt` picker (cmd+t)

Ghostty cmd+t → tmux prefix+W → `wt` in a popup. Slots first (`α alpha`…`ω omega`, cyan), then base (`◆`), then temp (`⏳`, dimmed). Enter opens/attaches a tmux session rooted at the worktree (named after the slot's Linear project from its linav tag, e.g. `γ Operation Updates Linear Actually Works`, or `α alpha` when untagged; temp ones `⏳ <name>`. Sessions are matched by path and renamed when the project changes, keeping a priority emoji). `ctrl-x` deletes the selected temp worktree, `ctrl-g` runs `wt gc`. Opening it also runs auto-free (`linav free`) in the background.

## Setup / repair

- `~/.dotfiles/scripts/setup-henry-worktrees.sh` (idempotent) creates dev/main/staging and all 24 slots, detached at `origin/dev`, with deps installed.
- Slot dir deleted by hand → `git -C ~/HenryLabs/henry/dev worktree prune`, then re-run the script.
- Source of truth for `wt`, `linav` and `claude-slot-guard`: `~/.dotfiles/.local/bin/`; this skill: `~/.dotfiles/claude/skills/henry-worktrees/`.
