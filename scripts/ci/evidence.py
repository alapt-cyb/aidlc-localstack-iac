#!/usr/bin/env python3
"""Assemble the deployment evidence record (schema aidlc.evidence.deployment/v1).

    evidence.py --dir <deploy out dir> --root <root> --git-sha <sha> --reason deploy|recover|rollback
                [--expected-fingerprint <fp>] [--rollback-of <ref>] [--agent-session <id>]

Reads the files deploy.yml produced in --dir (change-summary.json, fingerprint, conftest.json,
outputs.json, verification.json, service-verification.json, apply.json, drift.json) and looks up
the GitHub side (pull request, reviews, PR checks, release-gate and apply approvals) through the
REST API with GITHUB_TOKEN. A lookup that fails is recorded as unavailable with its reason, never
guessed (Standard MCP layer rule 6). Writes <dir>/deployment-record.json and a Markdown summary to
GITHUB_STEP_SUMMARY. Stdlib only.

result:
  LIVE    apply succeeded, verification READY, service READY or SKIPPED, no drift after apply
  FAILED  anything else - DEPLOYA decides on rollback (deploy.yml never rolls back by itself)
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

API = os.environ.get("GITHUB_API_URL", "https://api.github.com")
REPO = os.environ.get("GITHUB_REPOSITORY", "")
SERVER = os.environ.get("GITHUB_SERVER_URL", "https://github.com")


def gh(path: str) -> Any:
    token = os.environ.get("GITHUB_TOKEN", "")
    req = urllib.request.Request(f"{API}{path}", headers={
        "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28",
        **({"Authorization": f"Bearer {token}"} if token else {}),
    })
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def safe(fn, *a) -> Any:
    try:
        return fn(*a)
    except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError, KeyError, IndexError, ValueError) as exc:
        return {"unavailable": f"{type(exc).__name__}: {exc}"[:300]}


def load(d: Path, name: str, default: Any = None) -> Any:
    p = d / name
    if not p.is_file():
        return default
    text = p.read_text(encoding="utf-8").strip()
    if name.endswith(".json"):
        try:
            return json.loads(text) if text else default
        except json.JSONDecodeError:
            return {"unparseable": text[:300]}
    return text


def pull_request(sha: str) -> dict:
    prs = gh(f"/repos/{REPO}/commits/{sha}/pulls")
    merged = [p for p in prs if p.get("merged_at")]
    if not merged:
        return {"unavailable": f"no merged pull request contains {sha[:12]} (direct push to main?)"}
    n = merged[0]["number"]
    pr = gh(f"/repos/{REPO}/pulls/{n}")
    reviews = gh(f"/repos/{REPO}/pulls/{n}/reviews")
    head = pr["head"]["sha"]
    return {
        "number": n, "url": pr["html_url"], "title": pr["title"],
        "author": pr["user"]["login"], "head_sha": head, "merge_commit_sha": pr.get("merge_commit_sha"),
        "merged_at": pr.get("merged_at"), "merged_by": (pr.get("merged_by") or {}).get("login"),
        "labels": [l["name"] for l in pr.get("labels", [])],
        "reviews": [{"user": r["user"]["login"], "state": r["state"], "submitted_at": r.get("submitted_at"),
                     "commit": (r.get("commit_id") or "")[:12]} for r in reviews],
    }


def checks(head_sha: str) -> list:
    runs = gh(f"/repos/{REPO}/commits/{head_sha}/check-runs?per_page=100").get("check_runs", [])
    return [{"name": c["name"], "conclusion": c.get("conclusion"), "url": c.get("html_url")} for c in runs]


def approvals(run_id: str | int) -> list:
    return [{"environment": [e["name"] for e in a.get("environments", [])], "state": a["state"],
             "user": a["user"]["login"], "comment": a.get("comment")} for a in gh(f"/repos/{REPO}/actions/runs/{run_id}/approvals")]


def release_gate(head_sha: str) -> list:
    runs = gh(f"/repos/{REPO}/actions/runs?head_sha={head_sha}&event=pull_request&per_page=50").get("workflow_runs", [])
    out = []
    for r in runs:
        if r.get("path", "").endswith("/plan.yml") or r.get("name") == "plan":
            out.append({"run": r["html_url"], "conclusion": r.get("conclusion"), "approvals": safe(approvals, r["id"])})
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", required=True)
    ap.add_argument("--root", required=True)
    ap.add_argument("--git-sha", required=True)
    ap.add_argument("--reason", required=True, choices=["deploy", "recover", "rollback"])
    ap.add_argument("--expected-fingerprint", default="")
    ap.add_argument("--rollback-of", default="")
    ap.add_argument("--agent-session", default="")
    args = ap.parse_args()
    d = Path(args.dir)

    summary = load(d, "change-summary.json", {}) or {}
    fp = load(d, "fingerprint", "")
    apply_r = load(d, "apply.json", {"outcome": "not-run"})
    verification = load(d, "verification.json", {"result": "NOT_RUN"})
    service = load(d, "service-verification.json", {"result": "SKIPPED"})
    drift = load(d, "drift.json", {"result": "NOT_RUN"})
    conftest = load(d, "conftest.json", [])
    outputs = load(d, "outputs.json", {}) or {}
    run_id = os.environ.get("GITHUB_RUN_ID", "")

    pr = safe(pull_request, args.git_sha)
    head = pr.get("head_sha") if isinstance(pr, dict) else None

    live = (apply_r.get("outcome") == "success" and verification.get("result") == "READY"
            and service.get("result") in ("READY", "SKIPPED") and drift.get("result") == "no-drift")
    env = summary.get("environment") or (outputs.get("environment") or {}).get("value") or {}
    record = {
        "schema": "aidlc.evidence.deployment/v1",
        "result": "LIVE" if live else "FAILED",
        "reason": args.reason,
        "rollback_of": args.rollback_of or None,
        "recorded_at": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
        "request": {"ticket": env.get("ticket"), "environment": env},
        "agents": {"deploya_execution": args.agent_session or None},
        "source": {"repository": REPO, "root": args.root, "git_sha": args.git_sha, "pull_request": pr},
        "ci": {"pr_checks": safe(checks, head) if head else {"unavailable": "no pull request head sha"},
               "release_gate": safe(release_gate, head) if head else {"unavailable": "no pull request head sha"}},
        "plan": {
            "fingerprint": fp, "expected_fingerprint": args.expected_fingerprint or None,
            "fingerprint_match": (fp == args.expected_fingerprint) if args.expected_fingerprint else None,
            "counts": summary.get("counts"), "resources": summary.get("resources"), "risk": summary.get("risk"),
            "artifact": f"deploy-{run_id}",
        },
        "policy": {
            "deny": [f["msg"] for r in conftest if isinstance(r, dict) for f in (r.get("failures") or [])],
            "warn": [w["msg"] for r in conftest if isinstance(r, dict) for w in (r.get("warnings") or [])],
        },
        "approvals": {"apply": safe(approvals, run_id) if run_id else []},
        "apply": apply_r,
        "outputs": {k: v.get("value") for k, v in outputs.items() if not v.get("sensitive")},
        "verification": verification,
        "service_verification": service,
        "drift": drift,
        "run": {"id": run_id, "attempt": os.environ.get("GITHUB_RUN_ATTEMPT"),
                "url": f"{SERVER}/{REPO}/actions/runs/{run_id}" if run_id else None,
                "actor": os.environ.get("GITHUB_ACTOR"), "triggered_by": os.environ.get("GITHUB_TRIGGERING_ACTOR")},
    }
    (d / "deployment-record.json").write_text(json.dumps(record, indent=2), encoding="utf-8")

    summary_md = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_md:
        prn = pr.get("number") if isinstance(pr, dict) else None
        rows = [
            ("Result", f"**{record['result']}** ({args.reason})"),
            ("Request", env.get("ticket")),
            ("Root", f"`{args.root}`"),
            ("Commit", f"`{args.git_sha[:12]}`"),
            ("Pull request", f"#{prn}" if prn else "unavailable"),
            ("Plan fingerprint", f"`{fp[:16]}`" + ("" if not args.expected_fingerprint else
                                                    (" matches RELA" if record["plan"]["fingerprint_match"] else " **differs from RELA**"))),
            ("Apply", apply_r.get("outcome")),
            ("Verification", verification.get("result")),
            ("Service", service.get("result")),
            ("Drift after apply", drift.get("result")),
        ]
        with open(summary_md, "a", encoding="utf-8") as fh:
            fh.write("### Deployment evidence\n| | |\n|---|---|\n")
            fh.writelines(f"| {k} | {v} |\n" for k, v in rows)
    print(json.dumps({"result": record["result"], "record": str(d / "deployment-record.json")}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
