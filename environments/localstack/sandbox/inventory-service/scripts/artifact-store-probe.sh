#!/usr/bin/env bash
# Terraform external data source for inventory-service.tf (BUGBASH-48). Read-only.
# Decides whether the inventory-service release can be deployed on this LocalStack:
#
#   artifact bucket   release.json   function exists   result
#   absent            -              -                 enabled=false  (fresh LocalStack: platform first)
#   present           absent         no                enabled=false  (waiting for the release restore)
#   present           absent         yes               ERROR          (never plan to destroy a live service)
#   present           present        -                 enabled=true
#
#   stdin : {"bucket", "release_key", "function_name", "endpoint"}
#   stdout: {"enabled": "true"|"false", "reason": "<text>"}
# Fails closed: any AWS CLI error (LocalStack down, bad credentials) exits non-zero and fails the plan.
# Uses only list-buckets, head-object and lambda list-functions: `s3api list-objects(-v2)` fails with
# "badly formed help string" on the runner's aws-cli 2.31.35 / Python 3.14.
set -euo pipefail
eval "$(jq -r '@sh "BUCKET=\(.bucket) KEY=\(.release_key) FN=\(.function_name) ENDPOINT=\(.endpoint)"')"
A=(aws)
[ -n "$ENDPOINT" ] && A+=(--endpoint-url "$ENDPOINT")   # empty endpoint = real AWS

result() { jq -n --arg e "$1" --arg r "$2" '{enabled: $e, reason: $r}'; }

BUCKETS=$("${A[@]}" s3api list-buckets --query "length(Buckets[?Name=='${BUCKET}'])" --output text)
if [ "$BUCKETS" = "0" ]; then
  result false "bootstrap: bucket ${BUCKET} does not exist yet"
  exit 0
fi

if ERR=$("${A[@]}" s3api head-object --bucket "$BUCKET" --key "$KEY" 2>&1 >/dev/null); then
  result true "release ${KEY} present"
  exit 0
fi
if ! grep -q '(404)' <<<"$ERR"; then
  echo "head-object s3://${BUCKET}/${KEY} failed: ${ERR}" >&2
  exit 1
fi

FUNCTIONS=$("${A[@]}" lambda list-functions --query "length(Functions[?FunctionName=='${FN}'])" --output text)
if [ "$FUNCTIONS" != "0" ]; then
  echo "s3://${BUCKET}/${KEY} is missing but function ${FN} is deployed: publish or restore the release first (refusing to plan its removal)" >&2
  exit 1
fi
result false "bootstrap: release ${KEY} not restored yet"
