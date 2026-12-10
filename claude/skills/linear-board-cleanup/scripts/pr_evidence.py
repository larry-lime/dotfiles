#!/usr/bin/env python3
"""Map Linear ticket IDs to GitHub PR evidence and a cleanup verdict.

Usage:
  pr_evidence.py [--refresh] [--repo-dir DIR] ENG-123 P-45 ENG-9=7824,7830 ...
  echo "ENG-123 P-45" | pr_evidence.py -

`ENG-9=7824,7830` adds PR numbers found on the ticket's Linear attachments
(for PRs whose title/branch don't carry the ticket ID).

Output: one TSV row per ticket: id, verdict, evidence.
Verdicts:
  SHIPPED        >=1 PR merged and on origin/main, nothing still open
  PARTIAL        something shipped, but another PR is still open
  MERGED_DEV     merged, not on origin/main yet (waiting for a release)
  OPEN           open PR(s) only (age since last update shown)
  ABANDONED      only closed-unmerged PRs
  NO_PR          no PR found by ID in title/branch (check attachments)
"""
import json, os, re, subprocess, sys, time
from datetime import datetime, timezone

REPO = "Henry-Social/henry"
CACHE = os.path.expanduser("~/.cache/linear-board-cleanup/prs.json")
ID_RE = re.compile(r"\b(ENG|P|CS|INF|MKT|BIZ|DES|GTM|AFF|FND)[-_ ](\d+)\b", re.I)
FIELDS = "number,title,state,isDraft,mergedAt,closedAt,updatedAt,baseRefName,headRefName,mergeCommit,author"


def sh(*cmd, cwd=None):
    return subprocess.run(cmd, cwd=cwd, check=True, capture_output=True, text=True).stdout


def load_prs(refresh):
    if not refresh and os.path.exists(CACHE) and time.time() - os.path.getmtime(CACHE) < 3600:
        return json.load(open(CACHE))
    prs = json.loads(sh("gh", "pr", "list", "-R", REPO, "--state", "all", "--limit", "20000", "--json", FIELDS))
    os.makedirs(os.path.dirname(CACHE), exist_ok=True)
    json.dump(prs, open(CACHE, "w"))
    return prs


def ids_in(text):
    return {f"{m.group(1).upper()}-{m.group(2)}" for m in ID_RE.finditer(text or "")}


def main():
    args = sys.argv[1:]
    refresh = "--refresh" in args
    repo_dir = os.path.expanduser("~/HenryLabs/henry/dev")
    if "--repo-dir" in args:
        repo_dir = args[args.index("--repo-dir") + 1]
        del args[args.index("--repo-dir"):args.index("--repo-dir") + 2]
    args = [a for a in args if a != "--refresh"]
    if args == ["-"] or not args:
        args = sys.stdin.read().split()

    wanted, extra = [], {}
    for a in args:
        tid, _, nums = a.partition("=")
        tid = tid.upper()
        wanted.append(tid)
        extra[tid] = {int(n) for n in nums.split(",") if n.strip().isdigit()}

    subprocess.run(["git", "fetch", "-q", "origin", "main"], cwd=repo_dir)
    main_shas = set(sh("git", "rev-list", "origin/main", cwd=repo_dir).split())
    log = sh("git", "log", "origin/main", "--format=%s%n%b", cwd=repo_dir)
    main_prs = {int(n) for n in re.findall(r"\(#(\d+)\)|Merge pull request #(\d+)", log) for n in n if n}
    main_ids = ids_in(log)

    prs = load_prs(refresh)
    by_num = {p["number"]: p for p in prs}
    by_id = {}
    for p in prs:
        for tid in ids_in(p["title"] + " " + p["headRefName"]):
            by_id.setdefault(tid, set()).add(p["number"])

    now = datetime.now(timezone.utc)

    def age(ts):
        return (now - datetime.fromisoformat(ts.replace("Z", "+00:00"))).days

    for tid in wanted:
        nums = sorted(by_id.get(tid, set()) | extra.get(tid, set()))
        shipped = merged = opened = closed = 0
        bits = []
        for n in nums:
            p = by_num.get(n)
            if not p:
                bits.append(f"#{n} ?")
                continue
            who = (p.get("author") or {}).get("login", "?")
            if p["state"] == "MERGED":
                sha = (p.get("mergeCommit") or {}).get("oid")
                on_main = sha in main_shas or n in main_prs
                shipped += on_main
                merged += not on_main
                bits.append(f"#{n} merged {p['mergedAt'][:10]} {'on-main' if on_main else 'into ' + p['baseRefName'][:30]} @{who}")
            elif p["state"] == "OPEN":
                opened += 1
                bits.append(f"#{n} {'draft' if p['isDraft'] else 'open'} idle {age(p['updatedAt'])}d @{who}")
            else:
                closed += 1
                bits.append(f"#{n} closed-unmerged {p['closedAt'][:10]} @{who}")
        if shipped and opened:
            v = "PARTIAL"
        elif shipped:
            v = "SHIPPED"
        elif opened:
            v = "OPEN"
        elif merged:
            v = "MERGED_DEV"
        elif closed:
            v = "ABANDONED"
        else:
            v = "NO_PR"
        if v in ("MERGED_DEV", "ABANDONED", "NO_PR") and tid in main_ids:
            bits.append("(ticket ID appears in a main commit message)")
        print(f"{tid}\t{v}\t{'; '.join(bits)}")


if __name__ == "__main__":
    main()
