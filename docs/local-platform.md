# Local platform

The local platform is the only part of this setup that is not on GitHub. It consists of the
pieces that must run next to LocalStack: the emulator and two GitHub Actions runners, all on one
Windows machine inside WSL Ubuntu.

| Component | Where | Notes |
|---|---|---|
| LocalStack | Docker container `localstack-aws`, `http://127.0.0.1:4566`, region `us-east-1` | Pro image with a **freemium** licence. **Persistence is off**: restarting the container, or WSL, deletes every resource, **including the Terraform state bucket** |
| IaC runner | `aidlc-wsl-20261203-145733`, labels `self-hosted, linux, x64, aidlc-localstack` | Serves this repository only. Runs as a systemd system service and has Docker access, which the checkov scan needs |
| App runner | `aidlc-wsl-inventory`, same labels | Serves `alapt-cyb/inventory-service` only. Runs as a systemd **user** service (`systemctl --user status actions-runner-inventory`) with linger enabled. Has no Docker access until WSL restarts, which the build doesn't need |

## Bootstrap (fresh LocalStack)

The Terraform state bucket must exist before `terraform init` can run:

```bash
aws --endpoint-url http://127.0.0.1:4566 s3 mb s3://aidlc-tfstate
```

Then dispatch the workflow with `apply=true`. The plan recreates every resource from code.

## Checks

```bash
curl -s http://127.0.0.1:4566/_localstack/info | jq '{edition, is_license_activated}'
gh api repos/alapt-cyb/aidlc-localstack-iac/actions/runners --jq '.runners[] | {name, status}'
gh api repos/alapt-cyb/inventory-service/actions/runners --jq '.runners[] | {name, status}'
```

## Security

This repository is **public** because GitHub environment reviewers need a public repository on this
plan, and the runner is a local machine. The workflow therefore never runs pull requests from
forks (`head.repo == this repo` guard). Do not remove that guard.
