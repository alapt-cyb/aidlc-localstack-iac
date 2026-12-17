#!/usr/bin/env python3
"""Publish the plan evidence of every planned root - the review package for RELA and DEPLOYA.

    pr_summary.py --evidence <dir with one sub-folder per root> --event pull_request|push [--sha <sha>]

pull_request: upserts ONE sticky comment on the PR (marker <!-- aidlc:rela-evidence -->) with a
              table per root and the same data as JSON inside <!-- aidlc:data ... -->, so RELA (via
              the source control MCP) reads it without parsing Markdown.
push (main):  plans of the merge commit. Finds the merged PR, reads the fingerprints RELA reviewed
              from its sticky comment and comments whether the merge commit plans the SAME changes.
              DEPLOYA passes the reviewed fingerprint to deploy.yml; a mismatch here tells it early
              that the plan changed after review (for example another environment change merged
              first) and needs a fresh review.
Always writes the Markdown to GITHUB_STEP_SUMMARY. Exit 0 unless the GitHub API write fails.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import urllib.request
from pathlib import Path

API = os.environ.get("GITHUB_API_URL", "https://api.github.com")
REPO = os.environ.get("GITHUB_REPOSITORY", "")
RUN_URL = f"{os.environ.get('GITHUB_SERVER_URL', 'https://github.com')}/{REPO}/actions/runs/{os.environ.get('GITHUB_RUN_ID', '')}"
MARKER = "<!-- aidlc:rela-evidence -->"
DATA_RE = re.compile(r"<!-- aidlc:data (\{.*?\}) -->", re.S)


def gh(method: str, path: str, body: dict | None = None):
    req = urllib.request.Request(f"{API}{path}", method=method, data=json.dumps(body).encode() if body else None, headers={
        "Accept": "application/vnd.github+json", "Authorization": f"Bearer {os.environ['GITHUB_TOKEN']}",
        "X-GitHub-Api-Version": "2022-11-28", "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r) if r.status != 204 else None


def read_root(d: Path) -> dict:
    def j(name, default=None):
        p = d / name
        try:
            return json.loads(p.read_text(encoding="utf-8")) if p.is_file() else default
        except json.JSONDecodeError:
            return default
    status = j("status.json", {})
    summary = j("change-summary.json", {}) or {}
    conftest = j("conftest.json", []) or []
    plan_txt = (d / "plan.txt").read_text(encoding="utf-8") if (d / "plan.txt").is_file() else ""
    line = next((l for l in plan_txt.splitlines() if l.startswith(("Plan:", "No changes"))), "")
    return {
        "root": status.get("root") or summary.get("root") or d.name,
        "status": {0: "ok", 3: "policy-denied"}.get(status.get("exit_code"), "failed"),
        "plan": line or "(no plan)",
        "fingerprint": (d / "fingerprint").read_text().strip() if (d / "fingerprint").is_file() else None,
        "ticket": (summary.get("environment") or {}).get("ticket"),
        "counts": summary.get("counts"),
        "risk": summary.get("risk"),
        "deny": [f["msg"] for r in conftest for f in (r.get("failures") or [])],
        "warn": [w["msg"] for r in conftest for w in (r.get("warnings") or [])],
    }


def markdown(title: str, roots: list[dict], extra: dict | None = None) -> str:
    out = [MARKER, f"### {title}", "", f"Run: {RUN_URL}", "",
           "| Root | Ticket | Status | Plan | Fingerprint | Policy | Risk hints |", "|---|---|---|---|---|---|---|"]
    for r in roots:
        risk = r.get("risk") or {}
        hints = [f"{k}: {len(v)}" for k, v in risk.items() if v]
        pol = f"{len(r['deny'])} deny / {len(r['warn'])} warn"
        fp = f"`{r['fingerprint'][:16]}`" if r["fingerprint"] else "-"
        if extra and r["root"] in extra:
            fp += f" {extra[r['root']]}"
        out.append(f"| `{r['root']}` | {r['ticket'] or '-'} | {r['status']} | {r['plan']} | {fp} | {pol} | {', '.join(hints) or 'none'} |")
    for r in roots:
        if r["deny"] or r["warn"]:
            out += ["", f"<details><summary>Policy messages - {r['root']}</summary>", ""]
            out += [f"- DENY {m}" for m in r["deny"]] + [f"- WARN {m}" for m in r["warn"]]
            out += ["", "</details>"]
    out += ["", "Artifacts: `rela-evidence-*` on the run (plan.txt, change-summary.json, conftest.json, checkov.txt).",
            "", f"<!-- aidlc:data {json.dumps({'schema': 'aidlc.pr-evidence/v1', 'run': RUN_URL, 'roots': roots})} -->"]
    return "\n".join(out)


def evidence_dirs(evidence: Path) -> list[Path]:
    """One folder per planned root. actions/download-artifact puts each artifact in its own sub-folder
    only when the pattern matches SEVERAL artifacts; a single match is extracted flat into the target
    folder itself. Without this, a one-root PR published an empty evidence table (roots: []) and the
    merge-commit plan was then reported as differing from the reviewed plan."""
    dirs = [d for d in sorted(evidence.iterdir()) if d.is_dir()]
    if (evidence / "status.json").is_file() or (evidence / "change-summary.json").is_file():
        dirs.insert(0, evidence)
    return dirs


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--evidence", required=True)
    ap.add_argument("--event", required=True)
    ap.add_argument("--pr", type=int)
    ap.add_argument("--sha", default=os.environ.get("GITHUB_SHA", ""))
    args = ap.parse_args()
    roots = [read_root(d) for d in evidence_dirs(Path(args.evidence))]

    if args.event == "pull_request":
        body = markdown("Plan evidence for release review (RELA)", roots)
        comments = gh("GET", f"/repos/{REPO}/issues/{args.pr}/comments?per_page=100")
        mine = [c for c in comments if MARKER in (c.get("body") or "")]
        if mine:
            gh("PATCH", f"/repos/{REPO}/issues/comments/{mine[0]['id']}", {"body": body})
        else:
            gh("POST", f"/repos/{REPO}/issues/{args.pr}/comments", {"body": body})
    else:
        reviewed: dict[str, str] = {}
        pr_number = None
        prs = [p for p in gh("GET", f"/repos/{REPO}/commits/{args.sha}/pulls") if p.get("merged_at")]
        if prs:
            pr_number = prs[0]["number"]
            for c in gh("GET", f"/repos/{REPO}/issues/{pr_number}/comments?per_page=100"):
                m = DATA_RE.search(c.get("body") or "") if MARKER in (c.get("body") or "") else None
                if m:
                    reviewed = {r["root"]: r.get("fingerprint") for r in json.loads(m.group(1)).get("roots", [])}
        verdict = {r["root"]: ("= reviewed plan" if reviewed.get(r["root"]) == r["fingerprint"]
                               else "**differs from reviewed plan - re-review before deploy**") for r in roots}
        body = markdown(f"Merge commit {args.sha[:12]}: plan for deployment (DEPLOYA)", roots, verdict).replace(MARKER, "<!-- aidlc:merge-plan -->")
        if pr_number:
            gh("POST", f"/repos/{REPO}/issues/{pr_number}/comments", {"body": body})

    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as fh:
            fh.write(markdown("Plan evidence", roots) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
