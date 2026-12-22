# Local platform

The local platform is the only part of this setup that is not on GitHub. It consists of the
pieces that must run next to LocalStack: the emulator and two GitHub Actions runners, all on one
Windows machine inside WSL Ubuntu.

| Component | Where | Notes |
|---|---|---|
| LocalStack | Docker container `localstack-aws`, `http://127.0.0.1:4566`, region `us-east-1` | Pro image with a **freemium** licence (the web app's status page marks Base / Ultimate services; unmarked = included). **Persistence is off**: restarting the container, or WSL, deletes every resource, **including the foundation** - re-run the bootstrap workflow first |
| IaC runner | `wsl-aidlc-localstack-iac` in `~/platform/runners/aidlc-localstack-iac/`, labels `self-hosted, linux, x64, aidlc-localstack` | Serves this repository only. systemd system service `actions.runner.alapt-cyb-aidlc-localstack-iac.wsl-aidlc-localstack-iac`, with Docker access (conftest and checkov run as containers) |
| App runner | `wsl-inventory-service` in `~/platform/runners/inventory-service/`, same labels | Serves `alapt-cyb/inventory-service` only. systemd system service `actions.runner.alapt-cyb-inventory-service.wsl-inventory-service`, with Docker access |

## Foundation (bootstrap)

Everything account-level is Terraform in `bootstrap/` (`modules/foundation`), applied by the
`bootstrap` workflow behind the `localstack` environment - not by a lab script:

| Store | LocalStack name | Protection |
|---|---|---|
| Terraform state | `aidlc-tfstate` | versioned (old versions 90 d), SSE-KMS `alias/aidlc-tfstate`, block public access, TLS only, state deletes only by the bootstrap role |
| Saved plans (deploy plan job -> gated apply job) | `aidlc-tfplans` | SSE-KMS `alias/aidlc-tfstate`, expire after 7 days |
| Deployment evidence | `aidlc-deploy-evidence` | Object Lock GOVERNANCE 30 d, versioned, SSE-KMS `alias/aidlc-evidence` |
| CI identity | OIDC provider + `aidlc-ci-plan/apply/evidence/bootstrap` | created, not enforced by LocalStack |

`aidlc-evidence` (platform root) holds records written before the foundation existed; it is no longer
written to.

## State layout

One state object per root:

```
s3://aidlc-tfstate/bootstrap/terraform.tfstate                       (foundation)
s3://aidlc-tfstate/environments/localstack/shared/platform/terraform.tfstate
s3://aidlc-tfstate/environments/localstack/sandbox/inventory-service/terraform.tfstate
s3://aidlc-tfstate/environments/localstack/test/<name>/terraform.tfstate
```

Read-only inspection:

```bash
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
export AWS_ENDPOINT_URL=http://127.0.0.1:4566
aws s3 ls s3://aidlc-tfstate --recursive
aws s3 ls s3://aidlc-deploy-evidence/deployments/ --recursive          # deployment records
aws ssm get-parameters-by-path --path /orders/test --recursive          # runtime config of an environment
aws secretsmanager list-secrets --query 'SecretList[].Name'             # secret containers (no values)
```

## Bootstrap / recovery (fresh LocalStack)

1. `sudo -H bash ~/platform/bin/localstack-reset.sh` - recreates LocalStack (wipes everything).
2. Foundation: `gh workflow run bootstrap.yml -R alapt-cyb/aidlc-localstack-iac --ref main -f target=localstack`,
   approve `localstack`. On an empty emulator it plans with a temporary local state, creates the
   state bucket, keys, plan bucket and evidence store, then moves its own state into the bucket.
3. Platform: `gh workflow run deploy.yml -R alapt-cyb/aidlc-localstack-iac --ref main -f environment=environments/localstack/shared/platform -f git_sha=$(git rev-parse origin/main) -f reason=recover`, approve `localstack`.
   Creates `aidlc-artifacts`, `aidlc-evidence` (legacy), `aidlc-deploy-smoke`.
4. Release store: `gh workflow run restore.yml -R alapt-cyb/inventory-service -f version=1.0.0`.
5. Service runtime: same as step 3 with `environment=environments/localstack/sandbox/inventory-service`.
6. Every other environment in `environments/localstack/`: same as step 3.

`reason=recover` re-applies an already approved commit; it needs the `localstack` approval but no
reviewed fingerprint. Use the commit in `latest-stable.json` if the evidence store survived, otherwise
the head of `main`.

Secrets after a wipe: the containers come back with step 3-6, their **values do not** (they were never
in Git or Terraform). The owner sets them again: `aws secretsmanager put-secret-value --secret-id <name>
--secret-string file://<local file>` - verification reports such secrets as `awaiting value` until then.

The first bootstrap on an emulator that already has `aidlc-tfstate` (created by the old reset script)
adopts that bucket (Terraform `import`) instead of creating it.

## Checks

```bash
systemctl list-units 'actions.runner.*' --no-pager
curl -s http://127.0.0.1:4566/_localstack/info | jq '{edition, is_license_activated}'
gh api repos/alapt-cyb/aidlc-localstack-iac/actions/runners --jq '.runners[] | {name, status}'
gh api repos/alapt-cyb/inventory-service/actions/runners --jq '.runners[] | {name, status}'
```

## Security

This repository is **public** because GitHub environment reviewers need a public repository on this
plan, and the runner is a local machine. `plan.yml` therefore never runs pull requests from forks on the
self-hosted runner (`head.repo == this repo` guard; `plan-result` fails such PRs). `validate.yml` runs on
GitHub-hosted runners only. Do not remove the guard.
