# POC runbook: Jira request -> IACA -> PR -> RELA -> merge -> DEPLOYA -> live

Proves the whole lifecycle with the smallest change: one S3 bucket for `ENV-30`. Every step names who
acts. Commands run in WSL Ubuntu unless noted.

## 0. One-time

1. Merge the env-spec restructure PR (this repository's foundation).
2. Apply `docs/github-setup.md` (environments `release` and `localstack`, branch protection).
3. Bootstrap LocalStack and recover platform + inventory-service: `docs/local-platform.md` steps 1-4.
   Expected: three deploy runs with `result: LIVE` (the inventory-service run after `restore.yml`).

## 1. Request (requester)

Create Jira issue `ENV-30` with the fields of `docs/examples/ENV-30-request.md`, or use the file.

## 2. IACA (host AI + Platform / ASD)

```text
/deploy-engineering iac-policy --ticket ENV-30 --ref /mnt/e/PES_Serviceline/aidlc-localstack-iac/docs/examples/ENV-30-request.md
```

IACA reads `docs/agent-contracts.md` (IACA section) through the repo and writes
`artifacts/iac/environments/localstack/test/orders/...`. **G1**: Platform / ASD review the spec and the
policy report, approve (ticket or `approve <ID>`). After `MR_ALLOWED` + `verify`, IACA opens the PR.

Check: PR has `validate` green, `plan (environments/localstack/test/orders)` green, sticky comment
with `Plan: 4 to add`, a fingerprint and `0 deny`.

## 3. RELA (host AI + Release Manager)

```text
/deploy-engineering release --ref <iac-policy artifact.md> --idea "<PR URL>"
```

RELA records go / no-go and the reviewed fingerprint. **G2**: Release Manager approves the RELA gate
and the `release-gate` job on the PR (Actions -> run -> Review deployments -> `release`).

## 4. Merge (human)

Merge the PR. `plan.yml` on `main` comments on the PR: fingerprint `= reviewed plan`.

## 5. DEPLOYA (host AI + Tech Lead + Platform / ASD)

```text
/deploy-engineering deployment --ref <release artifact.md>
```

**G3**: Tech Lead approves the rollout plan. After `DEPLOY_ALLOWED`, DEPLOYA dispatches `deploy.yml`
(`docs/agent-contracts.md`). **G4**: Platform / ASD approve `localstack` after reading the plan in the
run summary. Expected run summary: fingerprint matches RELA, apply OK, verification READY, drift none,
result **LIVE**.

## 6. Evidence (anyone)

```bash
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
alias awsl='aws --endpoint-url http://127.0.0.1:4566'
awsl s3api get-bucket-tagging --bucket orders-test-exports-use1                    # Ticket=ENV-30
awsl s3 cp s3://aidlc-evidence/deployments/environments/localstack/test/orders/latest-stable.json - \
  | jq '{result, ticket: .request.ticket, pr: .source.pull_request.number, sha: .source.git_sha,
         fingerprint: .plan.fingerprint, match: .plan.fingerprint_match, approvals, verification: .verification.result, drift: .drift.result}'
```

DEPLOYA comments the record on `ENV-30` and transitions it.

## 7. Negative tests (prove the controls)

| Test | How | Expected |
|---|---|---|
| Spec violates the standard | PR that removes `expiry_date` or misspells a capability (`storge:`) | `validate` fails (schema); nothing is planned |
| Plan changed after review | Merge another change to the same root before deploying, deploy with the old fingerprint | `deploy.yml` plan job fails: fingerprint differs; nothing applied |
| Unapproved commit | Dispatch with a SHA from a PR branch | plan job fails: not on main |
| Apply rejected | Reject `localstack` | apply job never runs; no state change |
| Manual drift is visible | Change the bucket by hand (`awsl s3api delete-bucket-encryption --bucket orders-test-exports-use1`), dispatch `reason=recover` at the deployed SHA | plan shows the encryption being restored; the approver sees it before G4 |
| Rollback | Second request adds a bucket `archive` and is deployed; dispatch `reason=rollback`, `git_sha` = the first deployment's SHA (`latest-stable.json` history) | plan destroys `archive` (DEL-01 warning on test tier), G4, record `reason: rollback`, LIVE; then a revert PR aligns `main` |
| Folder deletion | PR that deletes `environments/localstack/test/orders/` | `validate` fails: decommission through the approved flow |
