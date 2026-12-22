#!/usr/bin/env bash
# bootstrap.sh plan|apply <out dir>
#
# Plans / applies bootstrap/ (modules/foundation) for the target selected by
# .github/actions/aws-credentials (AIDLC_TARGET, STATE_BUCKET, PLAN_BUCKET, EVIDENCE_BUCKET).
# Used only by .github/workflows/bootstrap.yml: plan job, then the gated apply job.
#
# The state bucket holds bootstrap's own state, so the plan job decides a mode and records it:
#   remote  steady state: bootstrap/terraform.tfstate exists in the state bucket
#   adopt   the state bucket exists but was created outside Terraform (the old LocalStack reset):
#           remote backend + an import of the bucket, so it is brought under management, not recreated
#   fresh   nothing exists: plan and apply with a temporary local state file, then migrate it into
#           the bucket the apply just created
# The apply job re-creates exactly the same files for the recorded mode before applying the saved plan.
#
# Writes to <out dir>: mode, tfplan, tfplan.sha256, plan.txt, plan.json (local only), conftest.json,
# terraform.lock.hcl, and after apply: apply.log, outputs.json.
# Exit: 0 ok, 1 error, 3 policy deny.
set -euo pipefail

ACTION="${1:?usage: bootstrap.sh plan|apply <out dir>}"
OUT="$(realpath -m "${2:?usage: bootstrap.sh plan|apply <out dir>}")"
REPO="$(git rev-parse --show-toplevel)"
CONFTEST_IMAGE="${CONFTEST_IMAGE:-openpolicyagent/conftest:v0.62.0}"
KEY="bootstrap/terraform.tfstate"

die() { echo "::error::$*" >&2; exit 1; }

: "${AIDLC_TARGET:?run .github/actions/aws-credentials first}"
: "${STATE_BUCKET:?}" "${PLAN_BUCKET:?}" "${EVIDENCE_BUCKET:?}"
TD="$REPO/targets/$AIDLC_TARGET"
for f in backend.hcl target.tfvars bootstrap.tfvars; do [ -f "$TD/$f" ] || die "targets/$AIDLC_TARGET/$f missing"; done
grep -Eq "^bucket[[:space:]]*=[[:space:]]*\"$STATE_BUCKET\"" "$TD/backend.hcl" \
  || die "targets/$AIDLC_TARGET/backend.hcl bucket differs from STATE_BUCKET=$STATE_BUCKET in ci.env"

cd "$REPO/bootstrap"
mkdir -p "$OUT"
LOCAL_STATE="$OUT/bootstrap.tfstate"
VARS=(-var-file="$TD/target.tfvars" -var-file="$TD/bootstrap.tfvars"
      -var "state_bucket=$STATE_BUCKET" -var "plan_bucket=$PLAN_BUCKET" -var "evidence_bucket=$EVIDENCE_BUCKET")
LOCK=()
[ -f .terraform.lock.hcl ] && LOCK=(-lockfile=readonly)

# remote_init -reconfigure          normal init against the state bucket
# remote_init -migrate-state ...    move the local state of a fresh run into the bucket
remote_init() {
  terraform init -input=false -no-color "${LOCK[@]}" "$@" \
    -backend-config="$TD/backend.hcl" -backend-config="key=$KEY"
}

# Generated, never committed (.gitignore: bootstrap/zz_*.tf).
write_mode_files() {
  rm -f zz_*.tf
  case "$1" in
    fresh)
      printf 'terraform {\n  backend "local" {\n    path = "%s"\n  }\n}\n' "$LOCAL_STATE" > zz_backend_override.tf ;;
    adopt)
      printf 'import {\n  to = module.foundation.aws_s3_bucket.state\n  id = "%s"\n}\n' "$STATE_BUCKET" > zz_adopt.tf ;;
  esac
}

init_for_mode() {
  case "$1" in
    fresh) terraform init -input=false -no-color -reconfigure "${LOCK[@]}" ;;
    remote|adopt) remote_init -reconfigure ;;
  esac
}

if [ "$ACTION" = plan ]; then
  if aws s3api head-object --bucket "$STATE_BUCKET" --key "$KEY" >/dev/null 2>&1; then MODE=remote
  elif aws s3api head-bucket --bucket "$STATE_BUCKET" >/dev/null 2>&1; then MODE=adopt
  else MODE=fresh; fi
  echo "$MODE" > "$OUT/mode"
  echo "bootstrap mode: $MODE (target $AIDLC_TARGET, state bucket $STATE_BUCKET)"

  write_mode_files "$MODE"
  init_for_mode "$MODE"
  [ -f .terraform.lock.hcl ] && cp .terraform.lock.hcl "$OUT/terraform.lock.hcl"
  terraform validate -no-color
  terraform plan -input=false -no-color -lock-timeout=5m "${VARS[@]}" -out="$OUT/tfplan"
  terraform show -no-color "$OUT/tfplan" > "$OUT/plan.txt"
  terraform show -json "$OUT/tfplan" > "$OUT/plan.json"
  (cd "$OUT" && sha256sum tfplan > tfplan.sha256)
  rm -f zz_*.tf

  set +e
  docker run --rm -v "$OUT:/plan:ro" -v "$REPO/policies:/policies:ro" "$CONFTEST_IMAGE" \
    test /plan/plan.json --policy /policies/terraform --data /policies/exceptions.yaml \
    --output json --no-color > "$OUT/conftest.json"
  policy_rc=$?
  set -e
  grep -E '^(Plan:|No changes)' "$OUT/plan.txt" || true
  jq -r '.[] | (.failures // [])[] | "DENY  " + .msg' "$OUT/conftest.json" 2>/dev/null || true
  jq -r '.[] | (.warnings // [])[] | "WARN  " + .msg' "$OUT/conftest.json" 2>/dev/null || true
  [ $policy_rc -eq 0 ] || { echo "::error::policy-as-code denied the bootstrap plan (conftest.json)"; exit 3; }
  exit 0
fi

[ "$ACTION" = apply ] || die "first argument must be plan or apply"
MODE="$(cat "$OUT/mode")"
[[ "$MODE" =~ ^(remote|adopt|fresh)$ ]] || die "unknown mode '$MODE' in the plan artifact"
(cd "$OUT" && sha256sum -c tfplan.sha256)
[ -f "$OUT/terraform.lock.hcl" ] && [ ! -f .terraform.lock.hcl ] && cp "$OUT/terraform.lock.hcl" .terraform.lock.hcl && LOCK=(-lockfile=readonly)

write_mode_files "$MODE"
init_for_mode "$MODE"
set +e
terraform apply -input=false -no-color "$OUT/tfplan" 2>&1 | tee "$OUT/apply.log"
rc=${PIPESTATUS[0]}
set -e

if [ "$MODE" = fresh ]; then
  # Move the local state into the bucket the apply created - also after a partial failure, so no
  # created resource is left unrecorded on the runner disk.
  if aws s3api head-bucket --bucket "$STATE_BUCKET" >/dev/null 2>&1; then
    rm -f zz_*.tf
    remote_init -migrate-state -force-copy
    aws s3api head-object --bucket "$STATE_BUCKET" --key "$KEY" >/dev/null \
      || die "state migration did not write s3://$STATE_BUCKET/$KEY"
    rm -f "$LOCAL_STATE" "$LOCAL_STATE.backup"
    echo "bootstrap state migrated to s3://$STATE_BUCKET/$KEY"
  else
    die "apply did not create the state bucket; the local state stays at $LOCAL_STATE on this runner (do not delete the runner workspace)"
  fi
fi
rm -f zz_*.tf
terraform output -json > "$OUT/outputs.json" 2>/dev/null || echo '{}' > "$OUT/outputs.json"
exit "$rc"
