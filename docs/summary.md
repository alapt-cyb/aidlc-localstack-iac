# Summary: what was built, where it runs, and the path to AWS

Short version of [architecture.md](architecture.md). Status: POC, December 2026.

## Repositories

No new repositories. Infrastructure lives in one repo.

| Repo | Status | Holds |
|---|---|---|
| `alapt-cyb/aidlc-localstack-iac` | existing, restructured | environment specs (WHAT), modules (HOW), policies, workflows, evidence scripts. Every environment is a folder, not a repo. |
| `alapt-cyb/inventory-service` | existing, unchanged | application code only (build and publish the JAR). Its runtime infrastructure is in the IaC repo. |

The agents (IACA, RELA, DEPLOYA in `AIDLC_LTSA/deploy-engineering`) are unchanged and outside both repos.

## Flow

Jira request -> IACA writes `environment.yaml` (G1 Platform / ASD) -> PR -> `validate` + `plan`
(fingerprint, policy, evidence comment) -> RELA (G2 Release Manager, `release-gate`) -> human merge ->
DEPLOYA (G3 Tech Lead) dispatches `deploy.yml` -> plan must equal the reviewed fingerprint -> G4
Platform / ASD approve `localstack` -> apply, verify, drift check, evidence record -> LIVE or rollback.

## Where it runs today

| Piece | Runs on |
|---|---|
| Workflow orchestration, PR checks, approvals | GitHub (cloud) |
| `validate.yml`; `plan.yml` jobs `detect roots`, `evidence summary`, `plan-result`, `release-gate` | GitHub-hosted runner (cloud) |
| `plan.yml` plan job; `deploy.yml` plan and apply | **Laptop**: self-hosted runner in WSL (`aidlc-localstack`) |
| conftest, checkov (Docker) | **Laptop** (runner) |
| LocalStack: environments, `aidlc-tfstate`, `aidlc-evidence` | **Laptop** (`127.0.0.1:4566`) |
| Agents (orchestrator) | **Laptop** (WSL) |

`terraform apply` runs only inside the gated `deploy.yml` apply job, never by hand. That job
executes on the laptop runner because only the laptop can reach LocalStack.

## Limitations of the local POC

1. The laptop, WSL, the runner and LocalStack must be up, or plans and deploys queue or fail.
2. LocalStack has no persistence: a reset wipes state, environments and the evidence bucket (hence
   `reason=recover`).
3. Evidence is not audit-grade: the S3 copy lives in the emulator. The lasting copy is the GitHub run
   artifact (90 days).
4. One runner, one LocalStack: one deployment at a time.
5. Emulator, not AWS: free tier has no RDS, ECS or load balancers; IAM is not really enforced;
   behaviour can differ (the bucket-tag issue seen in the moto rehearsal).
6. Dummy credentials (`test`/`test`): the credential flow and permission boundaries are never exercised.
7. One GitHub account holds every role, so self-approval is possible (recorded in the evidence).
8. Public repo (environment reviewers on the free plan) with a self-hosted runner: relies on the fork guard.
9. Manual bootstrap (`sudo -H bash ~/platform/bin/localstack-reset.sh`) and manually started agents.

## Steps to move to real AWS

**Per AWS account (one-time, outside the pipeline)**

1. State bucket: versioned, KMS-encrypted, public access blocked.
2. Evidence bucket with Object Lock (records cannot be changed).
3. GitHub OIDC identity provider and two roles:
   * plan role: read-only plus state read/write and lock;
   * apply role: only the rights the modules need, trusted only for this repo, `main` and the
     approved GitHub environment.

**In this repository**

1. Add `targets/aws-<account>/backend.hcl` and `target.tfvars` (`emulator = false`).
2. Workflow changes (today they are LocalStack-only):
   * run plan and apply on GitHub-hosted runners (AWS is reachable from the internet, the laptop drops
     out); a runner inside AWS only if the network must stay private;
   * replace the dummy credentials with `aws-actions/configure-aws-credentials` (plan role in plan
     jobs, apply role in the apply job);
   * let `tf-plan.sh` accept `aws-*` targets (it refuses them today) and skip the LocalStack health
     check and endpoint for them;
   * write evidence to the real bucket without the local endpoint.
3. One GitHub environment per target (`aws-dev`, `aws-prod`): own reviewers, wait timer for prod,
   deployments from `main` only.
4. New environments under `environments/aws-<account>/<tier>/<name>/`. Specs, modules and policies
   do not change.
5. Account or organisation suffix in bucket names (S3 names are global).

**Organisation**

1. Private repo; environment reviewers on a private repo need GitHub Team or Enterprise.
2. Real teams in `CODEOWNERS`, `prevent_self_review: true`.
3. Service artifact bucket in AWS; `inventory-service` `build.yml` publishes through OIDC.
4. DEPLOYA reads the new state location; agents triggered from Jira.
5. Nightly drift check.

## Validation status

Done locally (WSL): fmt, validate, module tests 7/7, contract test, policy tests 11/11, repo validator
(7 of 7 planted defects caught), actionlint, shellcheck, end-to-end rehearsal on moto (fingerprint
match, wrong fingerprint refused, evidence record written). Not yet run: the workflows on GitHub and
anything against LocalStack.
