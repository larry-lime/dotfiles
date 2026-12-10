---
name: linear-board-cleanup
description: Clean up one person's Linear board at Henry Labs by reconciling their in-flight tickets (In Progress / In Review / Blocked) against what actually happened to the pull requests on GitHub, then reporting and fixing the drift. Use whenever Lawrence asks to clean up, rework, audit, tidy, groom or reconcile someone's Linear board or tickets ("clean up Isaac's board", "do Bill next", "whose board is the messiest", "why does Jack have 50 tickets in review", "close out the stale tickets"), or wants a per-person view of stale Linear work and idle PRs. Works one person at a time, reports first, and changes Linear only after approval.
---

# Linear board cleanup

Henry's boards drift because ticket status depends on automation that misses a lot: tickets stay `In Review` after their PR ships to production, after the PR is closed unmerged, or after work quietly stops. Nothing ever closes a stale ticket. The fix is to treat **GitHub as the source of truth** for each in-flight ticket and bring Linear back in line, one person at a time.

Pair this with the repo's `henry-linear` skill for workspace conventions (teams, statuses, templates). That skill says not to hand-flip status; this cleanup is the deliberate exception, because it repairs what the automation missed. It still follows the same spirit: evidence for every change, report first, apply on approval.

## Workflow (per person)

### 1. Pull their in-flight tickets

```
list_issues { assignee: "<email>", state: "started", limit: 250,
  fields: ["title","status","updatedAt","startedAt","project","team","priority","dueDate","parentId"] }
```

`state: "started"` covers In Progress, In Review and Blocked. Follow `cursor` if `hasNextPage`. Humans in the workspace come from `list_users` (skip app users such as Devin, Codex, Henry Sync).

### 2. Get PR evidence

```bash
python3 ~/.claude/skills/linear-board-cleanup/scripts/pr_evidence.py ENG-4176 P-3652 CS-191 ...
```

Pass every ticket ID. The script indexes all PRs in `Henry-Social/henry` by the ticket IDs in their titles and branch names (cached for an hour; `--refresh` to rebuild), checks which merged PRs are on `origin/main`, and prints one row per ticket: ID, verdict, evidence. The first run takes about a minute.

### 3. Chase every `NO_PR`

A ticket that moves teams gets a new ID (`P-3659` became `ENG-3016`), so its PR title carries the old one and the script can't match it. For each `NO_PR` ticket, read its attachments:

```
get_issue { id: "ENG-3016", fields: ["attachments"] }
```

Then re-run the script with the attached PR numbers: `pr_evidence.py ENG-3016=9402 MKT-4=9314`. On the first board this turned 13 of 15 `NO_PR` rows into real verdicts, so don't skip it. What remains is truly PR-less: non-code work, or work that never started.

### 4. Decide per verdict

| Verdict | Meaning | Action |
|---|---|---|
| `SHIPPED` | PR merged and on `main`, nothing open | Set `Complete`. Evidence-backed, so these go in one batch. |
| `MERGED_DEV` | Merged, waiting for a production release | Leave. It completes at release; if it's still here next time, it becomes `SHIPPED`. |
| `PARTIAL` | Some PRs shipped, one still open | Leave the status. List the open PR for the owner: finish it, or close it and complete the ticket. |
| `OPEN`, PR active (idle under 14 days) | Real work in flight | Leave. Fix the status only if it contradicts the PR (draft → In Progress, ready → In Review). |
| `OPEN`, PR idle 14+ days | Stalled | Owner's call: revive, or close the PR and cancel / backlog the ticket. Never cancel on idleness alone. |
| `ABANDONED` | Only closed-unmerged PRs | Owner's call: `Canceled` (dropped or superseded) or back to `Backlog` (still wanted). If the row says the ID appears in a `main` commit, the work probably landed through a different PR: confirm with `git log origin/main --grep <ID>` and complete it instead. |
| `NO_PR` (after step 3) | No code attached | Recent: leave. Stale: ask the owner whether it's done, dropped or still live. |

Two kinds of change come out of this, and they are handled differently:

- **Mechanical** (`SHIPPED` → Complete): GitHub proves it. Safe to apply to anyone's board once Lawrence approves the batch.
- **Judgment** (everything that cancels, demotes, or guesses at intent): belongs to the ticket's owner. On someone else's board, don't apply these; hand Lawrence a list he can send them, or offer to draft the message. On Lawrence's own board, ask him row by row or in groups.

### 5. Report

Lead with counts, then the buckets, most actionable first. Keep rows to one line: ID, short title, the evidence that justifies the verdict.

```
## <Name>: N in flight
- Complete now (SHIPPED): n
- Needs their call: n   (abandoned n · stalled PRs n · no PR n)
- Leave alone: n        (active PRs n · awaiting release n)

### Complete now
ENG-3016  Honey Birdette lingerie sets — #9402 merged Oct 30, on main
...
### Needs their call
...
```

Also call out anything structural you notice, since the point is a cleaner board and not only fewer rows: a pile of idle draft PRs, tickets with no project, long-past due dates, week-named projects that never closed, one PR attached to several tickets.

### 6. Apply on approval

```
save_issue { id: "ENG-3016", state: "Complete" }
```

- State names are per team; ENG uses `Complete`. Check `list_issue_statuses` for other teams before the first write.
- Don't comment on mechanical completions. The attached PR already is the evidence, and a hundred comments is a hundred notifications. Do leave a one-line comment when canceling or demoting, saying why.
- Never move a ticket backward without the owner's say-so.
- Leave project status alone. The Linear Project Sync rolls ticket status up within 15 minutes, so completed tickets close their projects on their own.
- After applying, re-list the person's started tickets and report the before and after counts.

### 7. Next person

Offer the next board. A quick way to rank who's worst: run step 1 for each human and compare counts and the age of the oldest ticket.

## Things that will trip you up

- **One PR, several tickets.** A stack's umbrella PR can be attached to several tickets; each gets the same verdict, which is right.
- **Stacked PRs** merged into a parent branch show as `MERGED_DEV` with `into <branch>`. If the parent later shipped, the ID usually appears in a `main` commit message and the row says so.
- **Held self-heal tickets** (`Self-heal … (held, …)`) are intentionally parked behind an open PR. Treat them as `OPEN`; idleness is expected, but very old ones are worth a question.
- **The current cycle is not a signal.** Every open ticket rolls into it week after week, so membership says nothing about activity.
- **The script reads the checkout at `~/HenryLabs/henry/dev`** and only runs `git fetch origin main` there. Pass `--repo-dir` to use another clone.
