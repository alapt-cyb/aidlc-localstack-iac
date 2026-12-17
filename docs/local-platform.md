# Local platform

The local platform is the only part of this setup that is not on GitHub. It consists of the
pieces that must run next to LocalStack: the emulator and two GitHub Actions runners, all on one
Windows machine inside WSL Ubuntu.

| Component | Where | Notes |
|---|---|---|
| LocalStack | Docker container `localstack-aws`, `http://127.0.0.1:4566`, region `us-east-1` | Pro image with a **freemium** licence. **Persistence is off**: restarting the container, or WSL, deletes every resource, **including the Terraform state bucket** |
| IaC runner | `wsl-aidlc-localstack-iac` in `~/platform/runners/aidlc-localstack-iac/`, labels `self-hosted, linux, x64, aidlc-localstack` | Serves this repository only. systemd system service `actions.runner.alapt-cyb-aidlc-localstack-iac.wsl-aidlc-localstack-iac`, with Docker access (conftest and checkov run as containers) |
| App runner | `wsl-inventory-service` in `~/platform/runners/inventory-service/`, same labels | Serves `alapt-cyb/inventory-service` only. systemd system service `actions.runner.alapt-cyb-inventory-service.wsl-inventory-service`, with Docker access |

## State layout

One state object per environment root in the bootstrap bucket:

```
s3://aidlc-tfstate/environments/localstack/shared/platform/terraform.tfstate
s3://aidlc-tfstate/environments/localstack/sandbox/inventory-service/terraform.tfstate
s3://aidlc-tfstate/environments/localstack/test/<name>/terraform.tfstate
```

(Before the env-spec restructure everything shared `smoke/terraform.tfstate`.) Read-only inspection:

```bash
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
alias awsl='aws --endpoint-url http://127.0.0.1:4566'
awsl s3 ls s3://aidlc-tfstate --recursive
awsl s3 ls s3://aidlc-evidence/deployments/ --recursive          # deployment records
```

## Bootstrap / recovery (fresh LocalStack)

The state bucket is the only thing created outside Terraform, because Terraform keeps its state in it.

1. `sudo -H bash ~/platform/bin/localstack-reset.sh` - recreates LocalStack and runs `s3 mb s3://aidlc-tfstate`.
2. Platform: `gh workflow run deploy.yml -R alapt-cyb/aidlc-localstack-iac --ref main -f environment=environments/localstack/shared/platform -f git_sha=$(git rev-parse origin/main) -f reason=recover`, approve `localstack`.
   Creates `aidlc-artifacts`, `aidlc-evidence`, `aidlc-deploy-smoke`.
3. Release store: `gh workflow run restore.yml -R alapt-cyb/inventory-service -f version=1.0.0`.
4. Service runtime: same as step 2 with `environment=environments/localstack/sandbox/inventory-service`.
   (Before the restructure this was "apply the same root again"; now each root is applied once.)
5. Every other environment in `environments/localstack/`: same as step 2.

`reason=recover` re-applies an already approved commit; it needs the `localstack` approval but no
reviewed fingerprint. Use the commit in `latest-stable.json` if the evidence bucket survived, otherwise
the head of `main`.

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
