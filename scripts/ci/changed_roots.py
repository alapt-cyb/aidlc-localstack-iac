#!/usr/bin/env python3
"""Which environment roots does a change touch?

    changed_roots.py --base <sha> --head <sha>          (pull_request / push)
    changed_roots.py --all                              (every root)

A root is a folder environments/<target>/<tier>/<name>/ that holds environment.yaml.

Rules
  * a file inside a root                         -> that root
  * modules/, policies/, targets/<t>/, templates/,
    scripts/ci/, .github/workflows/, .github/actions/ -> every root (of that target for targets/<t>/)
  * a root whose environment.yaml was deleted     -> error: deleting a folder would orphan its
    Terraform state and leave the infrastructure running. Decommissioning is a separate,
    explicitly approved flow (docs/architecture.md section 11).

Prints JSON on stdout: {"roots": [...], "removed": [...], "any": true|false}
Writes the same as GitHub step outputs when GITHUB_OUTPUT is set. Exit 1 when a root was removed.
Stdlib only.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

GLOBAL_PREFIXES = ("modules/", "policies/", "templates/", "scripts/ci/", ".github/workflows/", ".github/actions/")


def all_roots(repo: Path) -> list[str]:
    return sorted(
        str(p.parent.relative_to(repo)).replace("\\", "/")
        for p in repo.glob("environments/*/*/*/environment.yaml")
    )


def root_of(path: str) -> str | None:
    parts = path.split("/")
    if len(parts) >= 5 and parts[0] == "environments":
        return "/".join(parts[:4])
    return None


def changed_files(base: str, head: str) -> list[tuple[str, str]]:
    out = subprocess.run(
        ["git", "diff", "--name-status", "--no-renames", f"{base}...{head}"],
        check=True, capture_output=True, text=True,
    ).stdout
    rows = []
    for line in out.splitlines():
        status, _, path = line.partition("\t")
        rows.append((status.strip()[:1], path.strip()))
    return rows


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--base")
    ap.add_argument("--head", default="HEAD")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--repo", default=".")
    args = ap.parse_args()
    repo = Path(args.repo).resolve()
    existing = all_roots(repo)

    roots: set[str] = set()
    removed: list[str] = []
    if args.all or not args.base or set(args.base) == {"0"}:
        roots.update(existing)
    else:
        for status, path in changed_files(args.base, args.head):
            if path.startswith(GLOBAL_PREFIXES):
                roots.update(existing)
            elif path.startswith("targets/"):
                target = path.split("/")[1]
                roots.update(r for r in existing if r.split("/")[1] == target)
            else:
                r = root_of(path)
                if r is None:
                    continue
                if status == "D" and path == f"{r}/environment.yaml":
                    removed.append(r)
                elif r in existing:
                    roots.add(r)

    result = {"roots": sorted(roots), "removed": sorted(removed), "any": bool(roots)}
    print(json.dumps(result))
    gh_out = os.environ.get("GITHUB_OUTPUT")
    if gh_out:
        with open(gh_out, "a", encoding="utf-8") as fh:
            fh.write(f"roots={json.dumps(result['roots'])}\n")
            fh.write(f"any={'true' if result['any'] else 'false'}\n")
    if removed:
        for r in removed:
            print(f"::error::{r}: environment.yaml deleted. Removing a root orphans its state and leaves "
                  f"the infrastructure running; decommission through the approved flow instead.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
