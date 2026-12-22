#!/usr/bin/env bash
# Reads targets/$TARGET/ci.env and exports the job's AWS settings (see action.yml).
# ci.env is KEY=value lines only - it is parsed, never sourced, so it cannot run code.
set -euo pipefail

die() { echo "::error::$*" >&2; exit 1; }

[[ "${TARGET:-}" =~ ^[a-z0-9-]+$ ]] || die "invalid target '${TARGET:-}'"
[[ "${ROLE:-}" =~ ^(plan|apply|evidence|bootstrap)$ ]] || die "role must be plan, apply, evidence or bootstrap (got '${ROLE:-}')"
FILE="$GITHUB_WORKSPACE/targets/$TARGET/ci.env"
[ -f "$FILE" ] || die "targets/$TARGET/ci.env not found: the target is not wired into CI"

declare -A cfg=()
while IFS= read -r line || [ -n "$line" ]; do
  line="${line%$'\r'}"
  [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
  [[ "$line" =~ ^([A-Z][A-Z0-9_]*)=([A-Za-z0-9:/._@+-]*)$ ]] || die "targets/$TARGET/ci.env: unsupported line '$line'"
  cfg[${BASH_REMATCH[1]}]="${BASH_REMATCH[2]}"
done < "$FILE"

need() { [ -n "${cfg[$1]:-}" ] || die "targets/$TARGET/ci.env: $1 is required"; }
for k in AUTH AWS_REGION STATE_BUCKET PLAN_BUCKET EVIDENCE_BUCKET APPLY_ENVIRONMENT BOOTSTRAP_ENVIRONMENT; do need "$k"; done

{
  echo "AIDLC_TARGET=$TARGET"
  echo "AWS_REGION=${cfg[AWS_REGION]}"
  echo "AWS_DEFAULT_REGION=${cfg[AWS_REGION]}"
  echo "AWS_PAGER="
  echo "AWS_EC2_METADATA_DISABLED=true"
  echo "AWS_CONFIG_FILE=/dev/null"
  echo "AWS_SHARED_CREDENTIALS_FILE=/dev/null"
  echo "STATE_BUCKET=${cfg[STATE_BUCKET]}"
  echo "PLAN_BUCKET=${cfg[PLAN_BUCKET]}"
  echo "EVIDENCE_BUCKET=${cfg[EVIDENCE_BUCKET]}"
} >> "$GITHUB_ENV"

case "${cfg[AUTH]}" in
  emulator)
    need ENDPOINT_URL
    {
      echo "AWS_ACCESS_KEY_ID=test"
      echo "AWS_SECRET_ACCESS_KEY=test"
      echo "AWS_SESSION_TOKEN="
      echo "AWS_ENDPOINT_URL=${cfg[ENDPOINT_URL]}"
    } >> "$GITHUB_ENV"
    echo "credentials: LocalStack dummy keys, endpoint ${cfg[ENDPOINT_URL]} (emulator target '$TARGET'; role '$ROLE' is not assumed)"
    ;;
  oidc)
    key="$(tr '[:lower:]' '[:upper:]' <<<"$ROLE")_ROLE_ARN"
    need "$key"
    [[ "${cfg[$key]}" =~ ^arn:aws[a-z-]*:iam::[0-9]{12}:role/ ]] || die "targets/$TARGET/ci.env: $key is not an IAM role ARN"
    [ -n "${cfg[ENDPOINT_URL]:-}" ] && die "targets/$TARGET/ci.env: ENDPOINT_URL is for emulator targets only"
    [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] || die "the job needs 'permissions: id-token: write' to assume $key through OIDC"
    echo "role-arn=${cfg[$key]}" >> "$GITHUB_OUTPUT"
    echo "credentials: GitHub OIDC -> $ROLE role on target '$TARGET'"
    ;;
  *) die "targets/$TARGET/ci.env: AUTH must be emulator or oidc (got '${cfg[AUTH]}')" ;;
esac

{
  echo "auth=${cfg[AUTH]}"
  echo "region=${cfg[AWS_REGION]}"
  echo "apply-environment=${cfg[APPLY_ENVIRONMENT]}"
  echo "bootstrap-environment=${cfg[BOOTSTRAP_ENVIRONMENT]}"
} >> "$GITHUB_OUTPUT"
