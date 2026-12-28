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

    if exp.get("object_lock"):
        ok, o = aws.call("s3api", "get-object-lock-configuration", "--bucket", b)
        cfg = o.get("ObjectLockConfiguration", {}) if ok and isinstance(o, dict) else {}
        mode = cfg.get("Rule", {}).get("DefaultRetention", {}).get("Mode")
        results.append({"check": "object_lock", "expected": exp["object_lock"],
                        "observed": mode if cfg.get("ObjectLockEnabled") == "Enabled" else (o if not ok else None),
                        "pass": cfg.get("ObjectLockEnabled") == "Enabled" and mode == exp["object_lock"]})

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


def check_ssm_parameter(aws: Aws, c: dict) -> list[dict]:
    # String parameters only (non-secret); no --with-decryption, so a SecureString value is never read.
    exp = c.get("expect", {})
    ok, p = aws.call("ssm", "get-parameter", "--name", c["id"])
    results = [{"check": "exists", "expected": True, "observed": ok if ok else p, "pass": ok}]
    if ok and "type" in exp:
        t = p.get("Parameter", {}).get("Type")
        results.append({"check": "type", "expected": exp["type"], "observed": t, "pass": t == exp["type"]})
    return results


def check_secretsmanager_secret(aws: Aws, c: dict) -> list[dict]:
    # describe-secret only: metadata, never the value. A container whose value the owner has not set
    # yet passes, with value_state "awaiting value" (the first deploy creates the container).
    exp = c.get("expect", {})
    ok, s = aws.call("secretsmanager", "describe-secret", "--secret-id", c["id"])
    results = [{"check": "exists", "expected": True, "observed": ok if ok else s, "pass": ok}]
    if not ok:
        return results
    if exp.get("kms_key_alias"):
        kok, k = aws.call("kms", "describe-key", "--key-id", exp["kms_key_alias"])
        want = k.get("KeyMetadata", {}) if kok and isinstance(k, dict) else {}
        have = s.get("KmsKeyId") or ""
        match = bool(want) and (have in (want.get("Arn"), want.get("KeyId"), exp["kms_key_alias"])
                                or have.endswith(want.get("KeyId", "?")))
        results.append({"check": "kms_key", "expected": exp["kms_key_alias"], "observed": have, "pass": match})
    has_value = any("AWSCURRENT" in stages for stages in (s.get("VersionIdsToStages") or {}).values())
    results.append({"check": "value_state", "expected": "informational",
                    "observed": "value set" if has_value else "awaiting value (owner or rotation sets it)", "pass": True})
    return results


def check_kms_key(aws: Aws, c: dict) -> list[dict]:
    exp = c.get("expect", {})
    ok, k = aws.call("kms", "describe-key", "--key-id", c["id"])
    meta = k.get("KeyMetadata", {}) if ok and isinstance(k, dict) else {}
    enabled = ok and meta.get("KeyState") == "Enabled"
    results = [{"check": "exists", "expected": "Enabled", "observed": meta.get("KeyState") if ok else k, "pass": enabled}]
    if enabled and exp.get("rotation"):
        rok, r = aws.call("kms", "get-key-rotation-status", "--key-id", meta["KeyId"])
        on = rok and isinstance(r, dict) and r.get("KeyRotationEnabled") is True
        results.append({"check": "rotation", "expected": True, "observed": r.get("KeyRotationEnabled") if rok else r, "pass": on})
    return results


def _tag_name(obj: dict) -> str | None:
    return next((t.get("Value") for t in obj.get("Tags", []) if t.get("Key") == "Name"), None)


def _describe(aws: Aws, what: str, flag: str, ident: str, key: str) -> tuple[bool, Any]:
    ok, d = aws.call("ec2", what, flag, ident)
    items = d.get(key, []) if ok and isinstance(d, dict) else []
    return (True, items[0]) if items else (False, d)


def check_ec2_vpc(aws: Aws, c: dict) -> list[dict]:
    exp = c.get("expect", {})
    ok, v = _describe(aws, "describe-vpcs", "--vpc-ids", c["id"], "Vpcs")
    results = [{"check": "exists", "expected": True, "observed": ok if ok else v, "pass": ok}]
    if not ok:
        return results
    results.append({"check": "state", "expected": "available", "observed": v.get("State"), "pass": v.get("State") == "available"})
    if "cidr_block" in exp:
        results.append({"check": "cidr_block", "expected": exp["cidr_block"], "observed": v.get("CidrBlock"),
                        "pass": v.get("CidrBlock") == exp["cidr_block"]})
    if "name" in exp:
        results.append({"check": "name_tag", "expected": exp["name"], "observed": _tag_name(v), "pass": _tag_name(v) == exp["name"]})
    return results


def check_ec2_subnet(aws: Aws, c: dict) -> list[dict]:
    exp = c.get("expect", {})
    ok, s = _describe(aws, "describe-subnets", "--subnet-ids", c["id"], "Subnets")
    results = [{"check": "exists", "expected": True, "observed": ok if ok else s, "pass": ok}]
    if not ok:
        return results
    results.append({"check": "state", "expected": "available", "observed": s.get("State"), "pass": s.get("State") == "available"})
    for key, field in (("vpc_id", "VpcId"), ("cidr_block", "CidrBlock"), ("map_public_ip_on_launch", "MapPublicIpOnLaunch"), ):
        if key in exp:
            results.append({"check": key, "expected": exp[key], "observed": s.get(field), "pass": s.get(field) == exp[key]})
    if "name" in exp:
        results.append({"check": "name_tag", "expected": exp["name"], "observed": _tag_name(s), "pass": _tag_name(s) == exp["name"]})
    return results


def _rules(sg: dict) -> set[tuple]:
    out = set()
    for p in sg.get("IpPermissions", []):
        sources = [r.get("CidrIp") for r in p.get("IpRanges", [])] + [r.get("CidrIpv6") for r in p.get("Ipv6Ranges", [])]
        for src in sources or [None]:
            out.add((p.get("IpProtocol"), p.get("FromPort"), p.get("ToPort"), src))
    return out


def check_ec2_security_group(aws: Aws, c: dict) -> list[dict]:
    # expect.ingress is the COMPLETE inbound rule set: a missing or an extra rule fails.
    exp = c.get("expect", {})
    ok, g = _describe(aws, "describe-security-groups", "--group-ids", c["id"], "SecurityGroups")
    results = [{"check": "exists", "expected": True, "observed": ok if ok else g, "pass": ok}]
    if not ok:
        return results
    if "vpc_id" in exp:
        results.append({"check": "vpc_id", "expected": exp["vpc_id"], "observed": g.get("VpcId"), "pass": g.get("VpcId") == exp["vpc_id"]})
    if "ingress" in exp:
        want = {(r["protocol"], r["from_port"], r["to_port"], r["cidr"]) for r in exp["ingress"]}
        have = _rules(g)
        results.append({"check": "ingress_rules", "expected": sorted(map(list, want)), "observed": sorted(map(list, have), key=str),
                        "pass": have == want})
    if "name" in exp:
        results.append({"check": "name_tag", "expected": exp["name"], "observed": _tag_name(g), "pass": _tag_name(g) == exp["name"]})
    return results


def check_ec2_instance(aws: Aws, c: dict) -> list[dict]:
    # Mock EC2 (free LocalStack) reports the recorded state and the configured volume flag; no VM runs.
    exp = c.get("expect", {})
    ok, i = _describe(aws, "describe-instances", "--instance-ids", c["id"], "Reservations")
    inst = (i.get("Instances") or [None])[0] if ok else None
    results = [{"check": "exists", "expected": True, "observed": bool(inst) if ok else i, "pass": bool(inst)}]
    if not inst:
        return results
    results.append({"check": "state", "expected": exp.get("state", "running"), "observed": inst.get("State", {}).get("Name"),
                    "pass": inst.get("State", {}).get("Name") == exp.get("state", "running")})
    for key, field in (("instance_type", "InstanceType"), ("subnet_id", "SubnetId")):
        if key in exp:
            results.append({"check": key, "expected": exp[key], "observed": inst.get(field), "pass": inst.get(field) == exp[key]})
    if "security_group_ids" in exp:
        have = sorted(g["GroupId"] for g in inst.get("SecurityGroups", []))
        results.append({"check": "security_groups", "expected": sorted(exp["security_group_ids"]), "observed": have,
                        "pass": have == sorted(exp["security_group_ids"])})
    if exp.get("no_public_ip"):
        ip = inst.get("PublicIpAddress")
        results.append({"check": "no_public_ip", "expected": True, "observed": ip or None, "pass": not ip})
    if "name" in exp:
        results.append({"check": "name_tag", "expected": exp["name"], "observed": _tag_name(inst), "pass": _tag_name(inst) == exp["name"]})
    if "root_volume_encrypted" in exp:
        root = inst.get("RootDeviceName")
        vol = next((b.get("Ebs", {}).get("VolumeId") for b in inst.get("BlockDeviceMappings", []) if b.get("DeviceName") == root), None)
        vok, v = _describe(aws, "describe-volumes", "--volume-ids", vol, "Volumes") if vol else (False, "no root volume mapped")
        enc = v.get("Encrypted") if vok else None
        results.append({"check": "root_volume_encrypted", "expected": exp["root_volume_encrypted"], "observed": enc,
                        "pass": vok and enc == exp["root_volume_encrypted"]})
    return results


CHECKS: dict[str, Callable[[Aws, dict], list[dict]]] = {
    "s3_bucket": check_s3_bucket,
    "lambda_alias": check_lambda_alias,
    "ssm_parameter": check_ssm_parameter,
    "secretsmanager_secret": check_secretsmanager_secret,
    "kms_key": check_kms_key,
    "ec2_vpc": check_ec2_vpc,
    "ec2_subnet": check_ec2_subnet,
    "ec2_security_group": check_ec2_security_group,
    "ec2_instance": check_ec2_instance,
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
        print(f"{'PASS' if c['pass'] else 'FAIL'}  {c['type']:<18} {c['id']}")
        for r in c["results"]:
            if not r["pass"]:
                print(f"      {r['check']}: expected {r.get('expected')!r}, observed {r.get('observed')!r}")
    print(f"verification: {result}")
    return 0 if result == "READY" else 1


if __name__ == "__main__":
    sys.exit(main())
