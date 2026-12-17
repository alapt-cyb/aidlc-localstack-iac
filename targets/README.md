# Deployment targets

A **target** is where an environment is deployed: the LocalStack emulator today, an AWS account
later. It is chosen by the folder an environment lives in - `environments/<target>/<tier>/<name>/` -
and never by `environment.yaml` (the spec says *what* is needed; placement is a platform decision).

Each target folder holds two non-secret files that CI passes to every root under it:

| File | Used as | Holds |
|---|---|---|
| `backend.hcl` | `terraform init -backend-config=...` | State bucket, region, locking, endpoints. The state **key** is added by CI: `<root path>/terraform.tfstate` |
| `target.tfvars` | `terraform plan -var-file=...` | Provider settings: emulator flags, endpoint URL |

## localstack (POC)

State bucket `aidlc-tfstate` on LocalStack, created by `localstack-reset.sh`. Locking with the S3
lock file (`use_lockfile`). Credentials are the LocalStack dummies `test`/`test` set by the workflow.

## Adding a real AWS target (not done in the POC)

```
targets/aws-dev/backend.hcl
  bucket         = "<org>-tfstate-<account>-<region>"   # created by bootstrap/ (versioned, KMS, PAB, access logs)
  region         = "ap-south-1"
  use_lockfile   = true                               # or dynamodb_table for older Terraform
  encrypt        = true
  kms_key_id     = "alias/tfstate"
targets/aws-dev/target.tfvars
  target = { name = "aws-dev", emulator = false, endpoint_url = null, s3_use_path_style = false }
```

and in the workflows: a runner label for the target, and **OIDC** (`aws-actions/configure-aws-credentials`
with a per-target plan role and a separate apply role) instead of the dummy credentials. No access keys
in GitHub secrets. Then IACA can place a spec under `environments/aws-dev/<tier>/<name>/`; the
environment root files are unchanged.
