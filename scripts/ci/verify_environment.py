#!/usr/bin/env python3
"""Post-apply verification: does the live environment match what the root promised?

    verify_environment.py --outputs outputs.json [--endpoint http://127.0.0.1:4566] --out verification.json

Reads the root's `verification` output (schema aidlc.verification/v1, built by the modules from
environment.yaml) and checks every entry against the live target with read-only AWS CLI calls.
The workflow never hard-codes resource names: a new capability adds a check type here and a
`verification` entry in its module.

Result: READY (all checks pass) or FAILED, written to --out and returned as exit 0 / 1.
Read-only: only head/get calls. Stdlib + aws CLI.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import subprocess
import sys
import time
from typing import Any, Callable


class Aws:
    def __init__(self, endpoint: str | None, region: str) -> None:
        self.base = ["aws"] + (["--endpoint-url", endpoint] if endpoint else []) + ["--region", region, "--output", "json"]
        self.env = dict(os.environ, AWS_PAGER="")

    def call(self, *args: str) -> tuple[bool, Any]:
        p = subprocess.run(self.base + list(args), capture_output=True, text=True, env=self.env, timeout=60)
        if p.returncode != 0:
            return False, (p.stderr or p.stdout).strip()[-400:]
        try:
            return True, json.loads(p.stdout) if p.stdout.strip() else {}
        except json.JSONDecodeError:
            return True, p.stdout.strip()


def check_s3_bucket(aws: Aws, c: dict) -> list[dict]:
    b, exp = c["id"], c.get("expect", {})
    results = []

    ok, _ = aws.call("s3api", "head-bucket", "--bucket", b)
    results.append({"check": "exists", "expected": True, "observed": ok, "pass": ok})
    if not ok:
        return results

    if "versioning" in exp:
        ok, v = aws.call("s3api", "get-bucket-versioning", "--bucket", b)
        observed = (v.get("Status") if ok and isinstance(v, dict) else None) or "Disabled"
        results.append({"check": "versioning", "expected": exp["versioning"], "observed": observed,
                        "pass": observed == exp["versioning"]})

    if "encryption" in exp:
        ok, e = aws.call("s3api", "get-bucket-encryption", "--bucket", b)
        algo = None
        if ok and isinstance(e, dict):
            rules = e.get("ServerSideEncryptionConfiguration", {}).get("Rules", [])
            algo = (rules[0].get("ApplyServerSideEncryptionByDefault", {}) if rules else {}).get("SSEAlgorithm")
        results.append({"check": "encryption", "expected": exp["encryption"], "observed": algo,
                        "pass": algo == exp["encryption"]})

    if exp.get("public_access_block"):
        ok, p = aws.call("s3api", "get-public-access-block", "--bucket", b)
        cfg = p.get("PublicAccessBlockConfiguration", {}) if ok and isinstance(p, dict) else {}
        keys = ("BlockPublicAcls", "BlockPublicPolicy", "IgnorePublicAcls", "RestrictPublicBuckets")
        observed = all(cfg.get(k) is True for k in keys)
        results.append({"check": "public_access_block", "expected": True, "observed": cfg or p, "pass": observed})

    if exp.get("tags"):
        ok, t = aws.call("s3api", "get-bucket-tagging", "--bucket", b)
        tags = {x["Key"]: x["Value"] for x in t.get("TagSet", [])} if ok and isinstance(t, dict) else {}
        missing = {k: v for k, v in exp["tags"].items() if tags.get(k) != v}
        results.append({"check": "tags", "expected": exp["tags"], "observed": {k: tags.get(k) for k in exp["tags"]},
                        "pass": not missing})
    return results


def check_lambda_alias(aws: Aws, c: dict) -> list[dict]:
    exp = c.get("expect", {})
    ok, a = aws.call("lambda", "get-alias", "--function-name", exp["function_name"], "--name", exp["alias"])
    return [{"check": "exists", "expected": True, "observed": a.get("FunctionVersion") if ok else a, "pass": ok}]


CHECKS: dict[str, Callable[[Aws, dict], list[dict]]] = {
    "s3_bucket": check_s3_bucket,
    "lambda_alias": check_lambda_alias,
}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--outputs", required=True, help="terraform output -json")
    ap.add_argument("--endpoint", default=None)
    ap.add_argument("--out", required=True)
    ap.add_argument("--attempts", type=int, default=3)
    args = ap.parse_args()

    outputs = json.load(open(args.outputs, encoding="utf-8"))
    contract = (outputs.get("verification") or {}).get("value")
    started = dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")
    if not contract:
        report = {"schema": "aidlc.verification-result/v1", "result": "READY", "started_at": started,
                  "note": "root declares no verification contract", "checks": []}
        json.dump(report, open(args.out, "w", encoding="utf-8"), indent=2)
        print("No verification contract declared: nothing to check.")
        return 0

    aws = Aws(args.endpoint, contract.get("region") or os.environ.get("AWS_REGION", "us-east-1"))
    checked = []
    for c in contract.get("checks", []):
        fn = CHECKS.get(c.get("type"))
        if fn is None:
            checked.append({"type": c.get("type"), "id": c.get("id"), "pass": False,
                            "results": [{"check": "supported", "pass": False, "observed": "no checker for this type"}]})
            continue
        for attempt in range(1, args.attempts + 1):  # bounded retry for eventual consistency only
            results = fn(aws, c)
            if all(r["pass"] for r in results):
                break
            time.sleep(2 * attempt)
        checked.append({"type": c["type"], "id": c["id"], "attempts": attempt,
                        "pass": all(r["pass"] for r in results), "results": results})

    result = "READY" if all(c["pass"] for c in checked) else "FAILED"
    report = {
        "schema": "aidlc.verification-result/v1",
        "result": result,
        "environment": contract.get("environment"), "tier": contract.get("tier"), "ticket": contract.get("ticket"),
        "started_at": started,
        "finished_at": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
        "checks": checked,
    }
    json.dump(report, open(args.out, "w", encoding="utf-8"), indent=2)
    for c in checked:
        print(f"{'PASS' if c['pass'] else 'FAIL'}  {c['type']:<13} {c['id']}")
        for r in c["results"]:
            if not r["pass"]:
                print(f"      {r['check']}: expected {r.get('expected')!r}, observed {r.get('observed')!r}")
    print(f"verification: {result}")
    return 0 if result == "READY" else 1


if __name__ == "__main__":
    sys.exit(main())
