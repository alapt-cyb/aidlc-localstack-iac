# modules/params

Runtime configuration and secret **containers** for one environment, in the standard AWS layout.
Reached from a spec through the `config` capability (`modules/environment`), or called directly by
a custom root (for example a service runtime) that also attaches `read_policy_json` to its role.

```yaml
capabilities:
  config:
    parameters:               # non-secret -> SSM String  /<app>/<tier>[/<name>]/<KEY>
      LOG_LEVEL: INFO
      FEATURE_EXPORT_V2: "false"
    secrets:                  # Secrets Manager container /<app>/<tier>[/<name>]/<name>, own KMS key
      - name: db-password
        description: Orders DB password (owner sets it; rotation later)
    publish_outputs: true     # default: storage bucket names -> /<...>/storage/<component>/bucket
```

| Data | Where | Value comes from |
|---|---|---|
| Non-secret values the app team chooses | SSM `String` | This spec (reviewed in the PR) |
| Values infrastructure produces (bucket names, endpoints) | SSM `String` | Terraform outputs (`publish_outputs`) |
| Secrets (passwords, API keys, certificates) | Secrets Manager, KMS key `alias/<app>-<tier>[-<name>]-config` | The owner, once, outside Git (`aws secretsmanager put-secret-value`), or a rotation function. **Never Terraform** |

Rules (enforced):
* no `aws_secretsmanager_secret_version` and no `SecureString` with a value in any plan (policy SEC-01 / SEC-02);
* every secret encrypted with a customer-managed key (ENC-02);
* a parameter key that looks like a secret (`*PASSWORD*`, `*TOKEN*`, `*API_KEY*` ...) is rejected;
* CI roles cannot read secret values or decrypt with this key (`modules/foundation`).

Loading at runtime (the application, with its own role and `read_policy_json`):
* ECS: task definition `secrets: [{ name, valueFrom: <secret ARN> }]` - injected at container start;
* Lambda: AWS Parameters and Secrets Lambda Extension, or the SDK at init with a cache;
* EKS: External Secrets Operator or the Secrets Store CSI driver;
* plain values: `GetParametersByPath` on the environment path at start-up.

Verification (`verify_environment.py`) checks that each parameter and secret exists and that the
secret uses the right key. It never reads a value. A secret with no value yet is reported as
`awaiting value`, not as a failure, so the owner can set it after the first deploy.
