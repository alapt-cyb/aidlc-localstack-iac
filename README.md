# aidlc-localstack-iac

The infrastructure-as-code repository for the `/deploy-engineering` agent tests. The Terraform targets a
local LocalStack (AWS emulator). Nothing here creates or costs anything on real AWS.

## What lives here

| File | Purpose | Owner |
|---|---|---|
| `main.tf` | Terraform and provider versions, the remote state backend, LocalStack endpoints, and the smoke-test bucket | Platform |
| `artifacts.tf` | `aidlc-artifacts`, the release artifact store that application pipelines upload JARs to | Platform |
| `.github/workflows/localstack.yml` | Plan on every PR. Gated apply on manual dispatch | Platform |
| `docs/local-platform.md` | The local runners and LocalStack this repository depends on | Platform |
| Future `*.tf` for services | Service runtimes, for example `inventory-service`. Raised by the iac-policy agent from an environment request | Agents, reviewed by Platform |

## How a change reaches LocalStack

1. A branch and pull request change the `*.tf` files. The agent opens the PR; the agent never merges.
2. The **PR check** runs `fmt`, `validate`, `plan` and a checkov policy scan (report only). The
   plan, its sha256 and the scan are attached to the run as the `tfplan` artifact.
3. A human reviews and **merges**.
4. Someone dispatches **LocalStack Terraform** on `main` with `apply=true`. This is the
   deployment agent after `DEPLOY_ALLOWED`, or a person for platform changes.
5. The `apply` job waits for the **`localstack` environment** reviewer. It checks the saved plan's
   sha256, applies exactly that plan, verifies the resources, and runs a drift check
   (`plan -detailed-exitcode` must report no changes).

```bash
gh workflow run localstack.yml -R alapt-cyb/aidlc-localstack-iac --ref main -f apply=true
```

Rollback means opening a revert PR, then running the same plan, review and gated apply.

## Rules

* No `terraform apply` from a laptop. State lives in `s3://aidlc-tfstate/smoke/terraform.tfstate` on
  LocalStack.
* Every AWS service you use must be listed in the provider `endpoints` block in `main.tf`.
* The LocalStack licence is **freemium**. The available services are S3, IAM, STS, Lambda, CloudWatch
  Logs/metrics, SSM, Secrets Manager, API Gateway (REST), SQS, SNS, DynamoDB, EventBridge, KMS and
  Route 53. The licence excludes ECS, ECR, ELB, RDS and Auto Scaling, and EC2 is API-only.
* No secrets in code. The `test` / `test` credentials are LocalStack dummies.
