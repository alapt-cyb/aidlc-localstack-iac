#!/usr/bin/env bash
# tf-plan.sh <root> <out dir>
#
# The ONE way this repository plans an environment root. Used by plan.yml (pull request and
# merge commit: evidence for RELA and DEPLOYA) and by deploy.yml (the plan that is approved and
# applied). Because both use the same script, their plan fingerprints are comparable.
#
# Writes to <out dir>:
#   tfplan, tfplan.sha256       saved plan (deploy.yml applies exactly this file)
#   plan.txt                    human-readable plan (sensitive values redacted by Terraform)
#   plan.json                   machine plan - local only, never uploaded (may hold sensitive values)
#   fingerprint                 sha256 of the normalised managed resource changes (see below)
#   change-summary.json         counts, resources, risk hints, planned environment identity (RELA input)
#   conftest.json               policy-as-code result (deny blocks, warn informs)
#   checkov.txt                 security scan of the plan (report only)
#
# Exit: 0 ok, 1 Terraform error, 3 policy deny. Every file is written before a policy exit so the
# evidence of a failed check is still uploaded.
set -euo pipefail

ROOT="${1:?usage: tf-plan.sh <root> <out dir>}"
OUT="$(realpath -m "${2:?usage: tf-plan.sh <root> <out dir>}")"
REPO="$(git rev-parse --show-toplevel)"
CONFTEST_IMAGE="${CONFTEST_IMAGE:-openpolicyagent/conftest:v0.62.0}"
CHECKOV_IMAGE="${CHECKOV_IMAGE:-bridgecrew/checkov:3.4.14}"

die() { echo "::error::$*" >&2; exit 1; }

[[ "$ROOT" =~ ^environments/[a-z0-9-]+/[a-z]+/[a-z0-9-]+$ ]] || die "not an environment root path: $ROOT"
[ -f "$REPO/$ROOT/environment.yaml" ] || die "$ROOT has no environment.yaml"
TARGET="$(cut -d/ -f2 <<<"$ROOT")"
[ -f "$REPO/targets/$TARGET/backend.hcl" ] || die "unknown target '$TARGET' (targets/$TARGET/)"

[ -f "$REPO/targets/$TARGET/ci.env" ] || die "target '$TARGET' is not wired into CI (targets/$TARGET/ci.env, targets/README.md)"
[ "${AIDLC_TARGET:-}" = "$TARGET" ] || die "no credentials for target '$TARGET': run .github/actions/aws-credentials with target $TARGET first"
if [ -n "${AWS_ENDPOINT_URL:-}" ]; then
  curl -fsS --max-time 10 "$AWS_ENDPOINT_URL/_localstack/info" >/dev/null \
    || die "The emulator is not reachable at $AWS_ENDPOINT_URL. Start it first (docs/local-platform.md)."
fi
aws sts get-caller-identity >/dev/null || die "the credentials for target '$TARGET' do not work (sts get-caller-identity)"

mkdir -p "$OUT"
bash "$REPO/scripts/ci/tf-init.sh" "$ROOT"
cd "$REPO/$ROOT"
[ -f .terraform.lock.hcl ] && cp .terraform.lock.hcl "$OUT/terraform.lock.hcl"
terraform validate -no-color

set +e
terraform plan -input=false -no-color -lock-timeout=5m \
  -var-file="$REPO/targets/$TARGET/target.tfvars" \
  -out="$OUT/tfplan"
rc=$?
set -e
[ $rc -eq 0 ] || die "terraform plan failed for $ROOT"

terraform show -no-color "$OUT/tfplan" > "$OUT/plan.txt"
terraform show -json "$OUT/tfplan" > "$OUT/plan.json"
(cd "$OUT" && sha256sum tfplan > tfplan.sha256)

# Fingerprint: what will change, independent of when/where the plan ran. Two plans of the same
# commit against the same state have the same fingerprint; any difference in resources, actions or
# planned values changes it. RELA records it; deploy.yml refuses to apply a plan whose fingerprint
# differs from the one RELA reviewed.
jq -S '[.resource_changes[]? | select(.mode == "managed" and .change.actions != ["no-op"])
        | {address, actions: .change.actions, after: .change.after, after_unknown: .change.after_unknown}]
       | sort_by(.address)' "$OUT/plan.json" | sha256sum | cut -d' ' -f1 > "$OUT/fingerprint"
FP="$(cat "$OUT/fingerprint")"

jq --arg root "$ROOT" --arg target "$TARGET" --arg fp "$FP" '
  def stateful: . as $t | ["aws_s3_bucket","aws_dynamodb_table","aws_db_instance","aws_rds_cluster","aws_efs_file_system","aws_ebs_volume","aws_kms_key"] | index($t) != null;
  [.resource_changes[]? | select(.mode == "managed")] as $rc
  | {
      schema: "aidlc.change-summary/v1",
      root: $root, target: $target, fingerprint: $fp,
      terraform_version: .terraform_version,
      environment: (.planned_values.outputs.environment.value // null),
      counts: {
        create:  ([$rc[] | select(.change.actions == ["create"])] | length),
        update:  ([$rc[] | select(.change.actions == ["update"])] | length),
        replace: ([$rc[] | select((.change.actions | index("create")) and (.change.actions | index("delete")))] | length),
        delete:  ([$rc[] | select(.change.actions == ["delete"])] | length),
        unchanged: ([$rc[] | select(.change.actions == ["no-op"])] | length)
      },
      resources: [$rc[] | select(.change.actions != ["no-op"]) | {address, type, actions: .change.actions}],
      risk: {
        iam_changes: [$rc[] | select((.type | startswith("aws_iam")) and .change.actions != ["no-op"]) | .address],
        stateful_deletes: [$rc[] | select((.type | stateful) and (.change.actions | index("delete"))) | .address],
        public_exposure: [$rc[] | select(.type == "aws_lambda_function_url" and .change.after.authorization_type == "NONE") | .address]
      },
      outputs_changed: [(.output_changes // {}) | to_entries[] | select(.value.actions != ["no-op"]) | .key]
    }' "$OUT/plan.json" > "$OUT/change-summary.json"

set +e
docker run --rm -v "$OUT:/plan:ro" -v "$REPO/policies:/policies:ro" "$CONFTEST_IMAGE" \
  test /plan/plan.json --policy /policies/terraform --data /policies/exceptions.yaml \
  --output json --no-color > "$OUT/conftest.json"
policy_rc=$?
docker run --rm -v "$OUT:/plan:ro" "$CHECKOV_IMAGE" -f /plan/plan.json --framework terraform_plan \
  --compact --quiet --soft-fail > "$OUT/checkov.txt" 2>&1
set -e

echo "---- $ROOT"
grep -E '^(Plan:|No changes)' "$OUT/plan.txt" || true
echo "fingerprint $FP"
jq -r '.[] | (.failures // [])[] | "DENY  " + .msg' "$OUT/conftest.json" 2>/dev/null || true
jq -r '.[] | (.warnings // [])[] | "WARN  " + .msg' "$OUT/conftest.json" 2>/dev/null || true

if [ $policy_rc -ne 0 ]; then
  echo "::error::policy-as-code denied the plan for $ROOT (see conftest.json)"
  exit 3
fi
