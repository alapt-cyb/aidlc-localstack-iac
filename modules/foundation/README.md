# modules/foundation

The account foundation: everything that must exist **before** any environment root can be planned.
Used only by `bootstrap/`, once per target (AWS account, or the LocalStack emulator). Platform owned.

| Resource | Purpose |
|---|---|
| `alias/<prefix>-tfstate` (KMS) | Encrypts state and saved plans. Usable by the plan, apply and bootstrap roles only |
| `alias/<prefix>-evidence` (KMS) | Encrypts the evidence store. Encrypt: evidence role. Decrypt: `evidence_reader_arns` |
| State bucket | Versioned, SSE-KMS, block public access, TLS only, old versions kept `state_noncurrent_days`. Deleting state objects (not lock files) is denied to everyone but the bootstrap role |
| Plan bucket | Saved `tfplan` files from the deploy plan job to the gated apply job. SSE-KMS, expires after `plan_retention_days` |
| Evidence bucket | Object Lock (default retention, GOVERNANCE or COMPLIANCE), versioned, SSE-KMS |
| GitHub OIDC provider | No access keys anywhere. `create_oidc_provider = false` if the account already has one |
| `<prefix>-ci-plan` | Trusted for PRs and `main`. ReadOnlyAccess, state lock, write saved plans |
| `<prefix>-ci-apply` | Trusted only for jobs in the apply GitHub environment(s). PowerUserAccess + workload IAM, cannot touch the CI roles |
| `<prefix>-ci-evidence` | Same trust as apply. `PutObject` on `deployments/*` only |
| `<prefix>-ci-bootstrap` | Trusted only for the bootstrap GitHub environment. Administrator (break-glass) |

Every CI role is **denied** `secretsmanager:GetSecretValue` and KMS decrypt with any key except the
state key: secret values never reach a pipeline. Applications read their secrets at start-up with
their own runtime role (`modules/params`).

Destroy protection: the keys, the state bucket and the evidence bucket have `prevent_destroy`.

On LocalStack the roles and policies are created but not enforced (IAM enforcement is off and
`AssumeRoleWithWebIdentity` accepts any token), so the emulator proves the shape, not the
permissions. Prove least privilege in an AWS sandbox account.
