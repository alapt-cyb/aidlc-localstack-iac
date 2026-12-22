#!/usr/bin/env bash
# verify-service.sh <outputs.json>
# Service verification contract (README "Service verification contract"), moved unchanged from the
# former localstack.yml "Verify service" step. Runs only when the root declares service_url;
# platform and storage-only environments skip it. Writes service-verification.json next to the input.
set -euo pipefail
OUTPUTS="${1:?usage: verify-service.sh <outputs.json>}"
RESULT="$(dirname "$OUTPUTS")/service-verification.json"
# AWS CLI target: credentials and, on an emulator, AWS_ENDPOINT_URL come from .github/actions/aws-credentials.
o() { jq -r --arg k "$1" '.[$k].value // empty' "$OUTPUTS"; }
URL=$(o service_url); URL=${URL%/}
if [ -z "$URL" ]; then
  echo "No service_url output: nothing to verify."
  jq -n '{result: "SKIPPED", reason: "no service_url output"}' > "$RESULT"; exit 0
fi
EXPECTED=$(o service_expected_version)
HEALTH_PATH=$(o service_health_path); HEALTH_PATH=${HEALTH_PATH:-/actuator/health}
FN=$(o service_function_name)
ALIAS=$(o service_alias); ALIAS=${ALIAS:-live}
MANIFEST=$(o service_release_manifest)
fail() { echo "::error::$1"; jq -n --arg r "$1" '{result: "FAILED", reason: $r}' > "$RESULT"; exit 1; }

echo "1) health: $URL$HEALTH_PATH (cold start can take ~20 s)"
ok=""
for i in $(seq 1 24); do
  if body=$(curl -fsS --max-time 30 "$URL$HEALTH_PATH" 2>/dev/null) && echo "$body" | jq -e '.status == "UP"' >/dev/null; then
    ok=1; echo "   $body"; break
  fi
  sleep 5
done
[ -n "$ok" ] || fail "Service is not healthy at $URL$HEALTH_PATH"

GOT=""
if [ -n "$EXPECTED" ]; then
  GOT=$(curl -fsS --max-time 30 "$URL/version" | jq -r .version)
  echo "2) version: expected $EXPECTED, got $GOT"
  [ "$GOT" = "$EXPECTED" ] || fail "Wrong version running: $GOT (expected $EXPECTED)"
fi

HAVE=""
if [ -n "$FN" ] && [ -n "$MANIFEST" ]; then
  WANT=$(aws s3 cp "$MANIFEST" - | jq -r .jar.lambda_code_sha256)
  HAVE=$(aws lambda get-function --function-name "$FN" --qualifier "$ALIAS" \
           --query Configuration.CodeSha256 --output text)
  echo "3) code: $FN:$ALIAS CodeSha256 $HAVE, release.json $WANT"
  [ "$HAVE" = "$WANT" ] || fail "$FN:$ALIAS is not running the published artifact"
fi

jq -n --arg url "$URL" --arg v "$GOT" --arg code "$HAVE" \
  '{result: "READY", url: $url, version: $v, code_sha256: $code}' > "$RESULT"
echo "service verification: READY"
