#!/usr/bin/env bash
# tf-init.sh <root> [provider lock file]
#
# Initialise an environment root against its target's backend. The state key is derived from the
# root path, so every environment has its own state object: <root>/terraform.tfstate.
# With a lock file argument (the one the plan used) and no committed lock file, that lock is used,
# so apply installs exactly the provider versions that produced the approved plan.
set -euo pipefail
ROOT="${1:?usage: tf-init.sh <root> [lock file]}"
LOCK_IN="${2:-}"
REPO="$(git rev-parse --show-toplevel)"
TARGET="$(cut -d/ -f2 <<<"$ROOT")"
cd "$REPO/$ROOT"
if [ -n "$LOCK_IN" ] && [ -f "$LOCK_IN" ] && [ ! -f .terraform.lock.hcl ]; then
  cp "$LOCK_IN" .terraform.lock.hcl
fi
LOCK_FLAG=()
if [ -f .terraform.lock.hcl ]; then
  LOCK_FLAG=(-lockfile=readonly)
else
  echo "::warning::$ROOT has no .terraform.lock.hcl: provider versions are resolved from the ~> constraints. Commit the lock file uploaded with the plan evidence."
fi
terraform init -input=false -no-color \
  -backend-config="$REPO/targets/$TARGET/backend.hcl" \
  -backend-config="key=$ROOT/terraform.tfstate" \
  "${LOCK_FLAG[@]}"
