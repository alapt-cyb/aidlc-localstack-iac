# Local platform

The local platform is the only part of this setup that is not on GitHub. It consists of the
pieces that must run next to LocalStack: the emulator and two GitHub Actions runners, all on one
Windows machine inside WSL Ubuntu.

| Component | Where | Notes |
|---|---|---|
| LocalStack | Docker container `localstack-aws`, `http://127.0.0.1:4566`, region `us-east-1` | Pro image with a **freemium** licence. **Persistence is off**: restarting the container, or WSL, deletes every resource, **including the Terraform state bucket** |
| IaC runner | `wsl-aidlc-localstack-iac` in `~/platform/runners/aidlc-localstack-iac/`, labels `self-hosted, linux, x64, aidlc-localstack` | Serves this repository only. systemd system service `actions.runner.alapt-cyb-aidlc-localstack-iac.wsl-aidlc-localstack-iac`, with Docker access (the checkov scan needs it) |
| App runner | `wsl-inventory-service` in `~/platform/runners/inventory-service/`, same labels | Serves `alapt-cyb/inventory-service` only. systemd system service `actions.runner.alapt-cyb-inventory-service.wsl-inventory-service`, with Docker access |

## Bootstrap (fresh LocalStack)

The Terraform state bucket must exist before `terraform init` can run:

```bash
aws --endpoint-url http://127.0.0.1:4566 s3 mb s3://aidlc-tfstate
```

Then dispatch the workflow with `apply=true`. The plan recreates every resource from code.

## Checks

```bash
systemctl list-units 'actions.runner.*' --no-pager
curl -s http://127.0.0.1:4566/_localstack/info | jq '{edition, is_license_activated}'
gh api repos/alapt-cyb/aidlc-localstack-iac/actions/runners --jq '.runners[] | {name, status}'
gh api repos/alapt-cyb/inventory-service/actions/runners --jq '.runners[] | {name, status}'
```

## Security

This repository is **public** because GitHub environment reviewers need a public repository on this
plan, and the runner is a local machine. The workflow therefore never runs pull requests from
forks (`head.repo == this repo` guard). Do not remove that guard.
