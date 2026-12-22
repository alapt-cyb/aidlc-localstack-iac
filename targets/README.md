# Deployment targets

A **target** is where an environment is deployed: the LocalStack emulator today, an AWS account
later. It is chosen by the folder an environment lives in - `environments/<target>/<tier>/<name>/` -
and never by `environment.yaml` (the spec says *what* is needed; placement is a platform decision).

Each target folder holds four non-secret files:

| File | Read by | Holds |
|---|---|---|
| `ci.env` | `.github/actions/aws-credentials` (every job that touches the target) | How CI authenticates (`AUTH=emulator` or `oidc`), region, the role per job purpose, state / plan / evidence bucket names, the GitHub environments that gate apply and bootstrap |
| `backend.hcl` | `terraform init -backend-config=...` | State bucket (must equal `ci.env` `STATE_BUCKET`), region, locking, endpoints. The state **key** is added by CI: `<root path>/terraform.tfstate` |
| `target.tfvars` | `terraform plan -var-file=...` | Provider settings: emulator flags, endpoint URL |
| `bootstrap.tfvars` | `scripts/ci/bootstrap.sh` | Account foundation settings: tags, GitHub repository and environments trusted by the CI roles, evidence retention |

`scripts/ci/validate_repo.py` checks that all four exist, that `ci.env` holds only `KEY=value` lines and
no credential-looking keys, and that the state bucket names agree.

## Credentials (no keys anywhere)

| Job | Role (`ci.env`) | Trusted for (OIDC `sub`) | Can | Cannot |
|---|---|---|---|---|
| PR / main plan, deploy plan | `PLAN_ROLE_ARN` | `pull_request`, `ref:refs/heads/main` | read resources, lock state, write saved plans | write state, read secret values |
| deploy apply, drift check | `APPLY_ROLE_ARN` | `environment:<APPLY_ENVIRONMENT>` (G4) | apply the saved plan, workload IAM | change CI roles, read secret values, decrypt app keys |
| store evidence | `EVIDENCE_ROLE_ARN` | `environment:<APPLY_ENVIRONMENT>` | append `deployments/*` | anything else |
| bootstrap | `BOOTSTRAP_ROLE_ARN` | `environment:<BOOTSTRAP_ENVIRONMENT>` | the foundation (break-glass) | - |

On the emulator (`AUTH=emulator`) the roles exist but are not assumed: the action sets the LocalStack
dummy keys and `AWS_ENDPOINT_URL`. The workflows and scripts are the same for both.

## localstack (POC)

Foundation from `bootstrap/`: state bucket `aidlc-tfstate` (versioned, SSE-KMS), plan bucket
`aidlc-tfplans` (7-day expiry), evidence store `aidlc-deploy-evidence` (Object Lock GOVERNANCE 30 d).
LocalStack does not enforce IAM, so the roles prove the shape, not the permissions.

## Adding a real AWS target

1. `targets/aws-dev/`:
   ```
   ci.env            AUTH=oidc, AWS_REGION, STATE_BUCKET=<org>-tfstate-<account>-<region>, PLAN_BUCKET,
                     EVIDENCE_BUCKET, APPLY_ENVIRONMENT=apply-aws-dev, BOOTSTRAP_ENVIRONMENT=bootstrap-aws-dev,
                     PLAN_ROLE_ARN / APPLY_ROLE_ARN / EVIDENCE_ROLE_ARN / BOOTSTRAP_ROLE_ARN (after step 3)
   backend.hcl       bucket = <STATE_BUCKET>, region, use_lockfile = true, kms_key_id = "alias/aidlc-tfstate"
   target.tfvars     target = { name = "aws-dev", emulator = false, endpoint_url = null, s3_use_path_style = false }
   bootstrap.tfvars  tags, github = { repository, apply_environments = ["apply-aws-dev"], bootstrap_environment = "bootstrap-aws-dev" },
                     evidence_retention = { mode = "COMPLIANCE", days = 2555 } for production
   ```
2. GitHub environments `apply-aws-dev` and `bootstrap-aws-dev` with required reviewers (Platform / ASD).
3. First bootstrap, once, by a Platform administrator (the CI roles do not exist yet) from an admin
   session: `AIDLC_TARGET=aws-dev STATE_BUCKET=... PLAN_BUCKET=... EVIDENCE_BUCKET=... bash scripts/ci/bootstrap.sh plan <dir>`
   then `... apply <dir>`. Put the printed role ARNs in `ci.env`. Every later foundation change runs
   through `bootstrap.yml`.
4. A runner that can reach the account (GitHub-hosted is fine for AWS; ephemeral self-hosted otherwise).

Then IACA can place a spec under `environments/aws-dev/<tier>/<name>/`; the environment root files and
the workflows are unchanged.
