# aidlc-localstack-iac

Infrastructure-as-code repository for the `/deploy-engineering` agents (IACA -> RELA -> DEPLOYA).
Environments are requested in Jira, specified in `environment.yaml` (WHAT), built from reusable
Terraform modules (HOW), reviewed and approved through pull requests and GitHub environments, applied
only by the gated `deploy.yml`, verified, and recorded as evidence. The POC target is a local
LocalStack (AWS emulator); nothing here creates or costs anything on real AWS.

**Start with [docs/architecture.md](docs/architecture.md)** (design, diagram, gates, evidence).

| Path | Purpose | Changed by |
|---|---|---|
| `environments/<target>/<tier>/<name>/environment.yaml` | What one environment needs (one Terraform root, one state) | IACA via PR |
| `environments/.../*.tf` | Generic root files, copies of `templates/environment/` (CI-checked) | IACA copies |
| `modules/` | `spec` (contract), `environment` (blueprint), `storage`; placeholders for network / compute / database / iam | Platform |
| `targets/<target>/` | Backend and provider settings per deployment target | Platform |
| `schemas/environment.schema.json` | The spec contract | Platform |
| `policies/` | Policy-as-code (conftest), exceptions, policy index | Platform / Security |
| `.github/workflows/` | `validate.yml` (PR static), `plan.yml` (PR + main plan, evidence, release gate), `deploy.yml` (gated apply) | Platform |
| `scripts/ci/` | The single implementation of plan, verify and evidence used by the workflows | Platform |
| `docs/` | [summary](docs/summary.md), [architecture](docs/architecture.md), [agent contracts](docs/agent-contracts.md), [GitHub setup](docs/github-setup.md), [local platform](docs/local-platform.md), [POC runbook](docs/poc-runbook.md) | |

## How a change reaches LocalStack

1. IACA opens a PR that adds or changes an `environment.yaml` (after Platform / ASD approve it, G1).
2. `validate` and `plan` run: schema, tests, plan, fingerprint, policy. Evidence lands as a PR comment.
3. RELA scores the risk; the Release Manager approves `release-gate` (G2). A human merges.
4. DEPLOYA (after the Tech Lead, G3) dispatches `deploy.yml` with the merge commit and the reviewed
   plan fingerprint. Platform / ASD approve `localstack` (G4). The saved plan is applied, verified and
   drift-checked; the deployment record is stored in the write-once evidence store
   (`EVIDENCE_BUCKET` in `targets/<target>/ci.env`, Object Lock).

```bash
gh workflow run deploy.yml -R alapt-cyb/aidlc-localstack-iac --ref main \
  -f environment=environments/localstack/test/orders -f git_sha=<merge commit> \
  -f expected_plan_fingerprint=<reviewed fingerprint>
```

Rollback: `deploy.yml` with `reason=rollback` and the last stable commit, then a revert PR.

## Rules

* No `terraform apply` from a laptop or an agent. State: `s3://aidlc-tfstate/<root path>/terraform.tfstate`.
* Every AWS service a module uses must be in the provider `endpoints` block of `templates/environment/providers.tf`.
* The LocalStack licence is **freemium**: S3, IAM, STS, Lambda, CloudWatch Logs/metrics, SSM, Secrets
  Manager, API Gateway (REST), SQS, SNS, DynamoDB, EventBridge, KMS, Route 53. No ECS, ECR, ELB, RDS,
  Auto Scaling; EC2 is API-only.
* No secrets in code, Git, plans or state. CI credentials come only from
  `.github/actions/aws-credentials`: LocalStack dummies on the emulator, GitHub OIDC roles on AWS
  (`bootstrap/`). Applications get configuration from Parameter Store and secrets from Secrets Manager
  at start-up (`modules/params`, spec capability `config`); Terraform creates secret containers, never values.
* A target is bootstrapped once (`bootstrap.yml`): state bucket, KMS keys, saved-plan bucket,
  evidence store, CI roles. Nothing deploys to a target before that.
* Do not delete an environment folder to remove an environment (CI blocks it; see architecture §11).

## Service verification contract

After every apply, `scripts/ci/verify-service.sh` checks the running service, but only when the root
declares these outputs (inventory-service does; storage environments do not).

| Output | Required | Used for |
|---|---|---|
| `service_url` | yes, turns the check on | Base URL, for example a Lambda Function URL |
| `service_expected_version` | recommended | `GET <url>/version` must return this `version` |
| `service_health_path` | no, default `/actuator/health` | Must return `{"status":"UP"}` within about 2 minutes |
| `service_function_name` | with the manifest | Lambda function to inspect |
| `service_alias` | no, default `live` | Alias that serves traffic |
| `service_release_manifest` | with the function | `s3://aidlc-artifacts/<service>/<version>/release.json`. The alias's `CodeSha256` must equal `jar.lambda_code_sha256` |

Infrastructure checks come from each root's `verification` output (`scripts/ci/verify_environment.py`).
