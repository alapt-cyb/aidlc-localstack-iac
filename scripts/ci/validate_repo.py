#!/usr/bin/env python3
"""Repository contract checks that Terraform cannot do itself. Runs in validate.yml.

  1. every environments/<target>/<tier>/<name>/environment.yaml validates against
     schemas/environment.schema.json, and metadata.tier / metadata.name equal the folder names;
  2. the target folder exists in targets/ (backend.hcl + target.tfvars);
  3. boilerplate: providers.tf and variables.tf of every root equal templates/environment/;
     main.tf, outputs.tf and versions.tf too for blueprint roots (composition != custom);
  4. no Terraform state, plan or credential file is committed anywhere;
  5. every target is wired consistently: ci.env (KEY=value only, required keys, no credentials),
     backend.hcl bucket == ci.env STATE_BUCKET, bootstrap.tfvars present.

Needs PyYAML and jsonschema (pip install pyyaml jsonschema). Exit 1 on any finding.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

import yaml
from jsonschema import Draft202012Validator

REPO = Path(__file__).resolve().parents[2]
TEMPLATE = REPO / "templates" / "environment"
ALWAYS_SAME = ("providers.tf", "variables.tf")
BLUEPRINT_SAME = ("main.tf", "outputs.tf", "versions.tf")
FORBIDDEN_SUFFIXES = (".tfstate", ".tfstate.backup", ".tfplan")
FORBIDDEN_NAMES = ("tfplan", "credentials", ".env", "terraform.tfvars")
CI_ENV_REQUIRED = ("AUTH", "AWS_REGION", "STATE_BUCKET", "PLAN_BUCKET", "EVIDENCE_BUCKET",
                   "APPLY_ENVIRONMENT", "BOOTSTRAP_ENVIRONMENT")
CI_ENV_FORBIDDEN = re.compile(r"(SECRET|TOKEN|PASSWORD|ACCESS_KEY)", re.I)


def check_targets(findings: list[str]) -> None:
    for tdir in sorted(p for p in (REPO / "targets").iterdir() if p.is_dir()):
        t = f"targets/{tdir.name}"
        for f in ("backend.hcl", "target.tfvars", "ci.env", "bootstrap.tfvars"):
            if not (tdir / f).is_file():
                findings.append(f"{t}/{f}: missing (targets/README.md)")
        if not (tdir / "ci.env").is_file():
            continue
        cfg: dict[str, str] = {}
        for n, line in enumerate((tdir / "ci.env").read_text(encoding="utf-8").splitlines(), 1):
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            m = re.fullmatch(r"([A-Z][A-Z0-9_]*)=([A-Za-z0-9:/._@+-]*)", line.strip())
            if not m:
                findings.append(f"{t}/ci.env:{n}: only KEY=value lines (letters, digits, :/._@+-) are allowed")
                continue
            if CI_ENV_FORBIDDEN.search(m.group(1)):
                findings.append(f"{t}/ci.env:{n}: {m.group(1)} looks like a credential - targets use OIDC roles, never keys")
            cfg[m.group(1)] = m.group(2)
        for k in CI_ENV_REQUIRED:
            if not cfg.get(k):
                findings.append(f"{t}/ci.env: {k} is required")
        if cfg.get("AUTH") not in ("emulator", "oidc"):
            findings.append(f"{t}/ci.env: AUTH must be emulator or oidc")
        backend = (tdir / "backend.hcl").read_text(encoding="utf-8") if (tdir / "backend.hcl").is_file() else ""
        m = re.search(r'^\s*bucket\s*=\s*"([^"]+)"', backend, re.M)
        if cfg.get("STATE_BUCKET") and (not m or m.group(1) != cfg["STATE_BUCKET"]):
            findings.append(f"{t}: backend.hcl bucket must equal ci.env STATE_BUCKET ({cfg['STATE_BUCKET']})")


def main() -> int:
    findings: list[str] = []
    schema = json.loads((REPO / "schemas" / "environment.schema.json").read_text(encoding="utf-8"))
    validator = Draft202012Validator(schema)

    specs = sorted(REPO.glob("environments/*/*/*/environment.yaml"))
    stray = [p for p in REPO.glob("environments/**/environment.yaml") if p not in specs]
    for p in stray:
        findings.append(f"{p.relative_to(REPO)}: environment.yaml must be exactly at environments/<target>/<tier>/<name>/")

    for spec_path in specs:
        root = spec_path.parent
        rel = root.relative_to(REPO).as_posix()
        _, target, tier, name = rel.split("/")
        try:
            spec = yaml.safe_load(spec_path.read_text(encoding="utf-8"))
        except yaml.YAMLError as exc:
            findings.append(f"{rel}/environment.yaml: not valid YAML: {exc}")
            continue
        for err in sorted(validator.iter_errors(spec), key=lambda e: list(e.path)):
            loc = "/".join(str(x) for x in err.path) or "(root)"
            findings.append(f"{rel}/environment.yaml: {loc}: {err.message}")
        meta = (spec or {}).get("metadata", {}) or {}
        if meta.get("tier") != tier:
            findings.append(f"{rel}: metadata.tier '{meta.get('tier')}' must equal the folder '{tier}'")
        if meta.get("name") != name:
            findings.append(f"{rel}: metadata.name '{meta.get('name')}' must equal the folder '{name}'")
        for f in ("backend.hcl", "target.tfvars"):
            if not (REPO / "targets" / target / f).is_file():
                findings.append(f"{rel}: target '{target}' has no targets/{target}/{f}")

        same = ALWAYS_SAME + (BLUEPRINT_SAME if meta.get("composition", "blueprint") == "blueprint" else ())
        for f in same:
            actual = root / f
            if not actual.is_file():
                findings.append(f"{rel}/{f}: missing (copy templates/environment/{f})")
            elif actual.read_bytes().replace(b"\r\n", b"\n") != (TEMPLATE / f).read_bytes().replace(b"\r\n", b"\n"):
                findings.append(f"{rel}/{f}: differs from templates/environment/{f} (generic file, do not edit per environment)")

    check_targets(findings)

    for p in REPO.rglob("*"):
        if ".git" in p.parts or ".terraform" in p.parts or not p.is_file():
            continue
        if p.name.endswith(FORBIDDEN_SUFFIXES) or p.name in FORBIDDEN_NAMES:
            findings.append(f"{p.relative_to(REPO)}: state, plan or credential files must never be committed")

    for f in findings:
        print(f"::error::{f}")
    print(f"validate_repo: {len(specs)} environment(s), {len(findings)} finding(s)")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
