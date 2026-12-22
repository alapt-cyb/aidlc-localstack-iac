# Agentic environment provisioning: GitHub / Terraform foundation

Status: POC design, December 2026. Scope: the Git, Terraform and GitHub Actions side that the three
existing deploy agents (IACA, RELA, DEPLOYA in `AIDLC_LTSA/deploy-engineering`) operate against.
The agents themselves are unchanged and treated as external components.

Contents: [1 Current architecture](#1-current-architecture) ·
[2 Responsibilities](#2-iaca--rela--deploya-responsibilities) · [3 Jira invocation](#3-jira-invocation-flow) ·
[4 Artifact lifecycle](#4-github-artifact-lifecycle) · [5 Repositories](#5-repository-structure) ·
[6 Terraform](#6-terraform-structure) · [7 Lifecycle](#7-pr--plan--approval--apply-lifecycle) ·
[8 Gates](#8-human-gates) · [9 Evidence](#9-evidence-lifecycle) · [10 POC scope](#10-localstack-poc-scope) ·
[11 Deferred](#11-deferred-to-production) · [12 Open questions](#12-open-questions-and-assumptions) ·
[Validation](#validation-performed)

```mermaid
flowchart TB
  subgraph SRC["Request and standards"]
    JIRA["Jira environment request<br/>ENV-nn"]
    JMCP(["Jira MCP"])
    POL(["Confluence policy space<br/>via wiki MCP"])
  end

  subgraph AG["Agents (existing, external) - master_orchestrator.py"]
    IACA["IACA<br/>IaC and Policy agent"]
    RELA["RELA<br/>Release / review agent"]
    DEPLOYA["DEPLOYA<br/>Deployment agent"]
  end

  subgraph GH["GitHub: alapt-cyb/aidlc-localstack-iac"]
    SPEC["environment.yaml (WHAT)<br/>+ generic root files"]
    MODS["modules/ + targets/ (HOW)<br/>policies/ (controls + exceptions)"]
    PR["Pull request<br/>branch deploy/TICKET-id"]
    subgraph CI["GitHub Actions"]
      VAL["validate.yml<br/>schema, fmt, validate,<br/>terraform test, policy tests"]
      PLAN["plan.yml<br/>plan, fingerprint,<br/>conftest, checkov"]
      RG{{"release-gate<br/>environment release"}}
      MPLAN["plan.yml on main<br/>merge-commit plan<br/>= reviewed plan?"]
      DEP["deploy.yml<br/>plan, compare fingerprint"]
      APPLY{{"apply job<br/>environment localstack"}}
    end
    MAIN[("main<br/>approved Git state")]
  end

  subgraph TF["Terraform"]
    STATE[("State: s3://aidlc-tfstate/<br/>root path/terraform.tfstate<br/>lock file")]
  end

  TARGET["LocalStack 127.0.0.1:4566 (POC)<br/>AWS account (later)"]
  VERIFY["verify_environment.py<br/>verify-service.sh<br/>drift check"]
  EVID[("Evidence<br/>s3://aidlc-evidence/deployments/<br/>+ run artifact + Jira comment")]
  LIVE(["Environment live"])

  G1{{"G1 Platform / ASD<br/>IaC review"}}
  G2{{"G2 Release Manager<br/>risk + evidence"}}
  G3{{"G3 Tech Lead<br/>rollback plan, checks"}}
  G4{{"G4 Platform / ASD<br/>approve apply"}}

  JIRA --> JMCP --> IACA
  POL --> IACA
  POL --> RELA
  IACA -- "generates" --> SPEC
  MODS -. "composed by" .-> SPEC
  IACA -- "after MR_ALLOWED: branch + PR" --> PR
  G1 -. "orchestrator gate + CODEOWNERS review" .- PR
  PR --> VAL
  PR --> PLAN
  PLAN -- "reads" --> STATE
  PLAN -- "sticky evidence comment<br/>rela-evidence artifacts" --> RELA
  RELA -- "risk score, go / no-go,<br/>reviewed fingerprint" --> G2
  G2 --> RG
  RG --> MERGE["Human merge"]
  MERGE --> MAIN
  MAIN --> MPLAN
  MPLAN -- "merge-plan comment" --> DEPLOYA
  DEPLOYA --> G3
  G3 -- "DEPLOY_ALLOWED: dispatch<br/>git_sha + expected fingerprint" --> DEP
  DEP --> G4 --> APPLY
  APPLY -- "terraform apply saved plan" --> TARGET
  APPLY --> STATE
  APPLY --> VERIFY --> TARGET
  VERIFY --> EVID
  EVID -- "LIVE / FAILED record" --> DEPLOYA
  DEPLOYA -- "FAILED: dispatch rollback<br/>(last stable commit)" --> DEP
  DEPLOYA -- "LIVE" --> LIVE
  DEPLOYA -- "comment + transition" --> JIRA
```

Gates G1-G4 are human. No arrow from a pull request reaches `terraform apply` without passing G1, G2,
a human merge, G3 and G4.

---

## 1. Current architecture

Inspected on 16 Dec 2026: the AIDLC agent repository, the WSL lab (`~/platform`, runners), and the
GitHub repositories `alapt-cyb/aidlc-localstack-iac` (history up to `7e55edb`) and
`alapt-cyb/inventory-service`.

| Component | What exists | Observations that drive this design |
|---|---|---|
| Agents | `deploy-engineering/agents/deploy/{iac-policy,release,deployment}` run by `global-configuration/utilities/master_orchestrator.py`. The orchestrator writes briefs, scores Markdown, stops at `PENDING_APPROVAL`, hashes approved files and prints `MR_ALLOWED` / `DEPLOY_ALLOWED`. The host AI does the semantic work. | Agents **never apply** (`skill.md` rules 13-15, `mcp-layer.md`). IACA's output contract is `artifacts/iac/<repo path>/...` mirroring repo paths. DEPLOYA triggers "the approved pipeline". Both name GitLab in places; `scm_platforms.py` already supports GitHub. |
| IaC repo (before) | One flat root: `main.tf` (backend, provider, `aidlc-deploy-smoke`), `artifacts.tf` (`aidlc-artifacts`), `inventory-service.tf` (Lambda runtime, ENV-21, bootstrap probe for BUGBASH-48). One state key `smoke/terraform.tfstate`. `localstack.yml`: plan on PR, gated apply on dispatch, checkov report only. | Requirements hard-coded in `.tf` (no spec). Platform and service runtime share one state, so recovery needs **two applies of the same root**. No enforced policy. Evidence only in run summaries. No link between the reviewed plan and the applied plan. |
| Service repo | `inventory-service`: `build.yml` builds and publishes JAR + `release.json` to `s3://aidlc-artifacts`, image to GHCR. `restore.yml` re-publishes a version from GHCR after a LocalStack wipe. | Application delivery is already separate. It stays as is. |
| Lab | LocalStack (`lstk`, container `localstack-aws`, persistence off), `localstack-reset.sh` (recreates the emulator and `s3 mb s3://aidlc-tfstate`), two self-hosted runners in WSL with label `aidlc-localstack`, GitHub environment `localstack` with a reviewer. | Only the WSL runners reach `127.0.0.1:4566`. The reset wipes all state, so **the restructure needs no state migration now**. |

"Platform" in the existing setup means the shared, team-owned resources every service depends on: the
state bucket (bootstrap, outside Terraform), the artifact store `aidlc-artifacts`, and the smoke bucket.
The inventory-service Lambda, alias, Function URL, role and log group are a **service runtime
environment** (infrastructure) requested by ENV-21. Publishing a JAR is **application delivery** (service repo).

## 2. IACA -> RELA -> DEPLOYA responsibilities

| | IACA (iac-policy) | RELA (release) | DEPLOYA (deployment) |
|---|---|---|---|
| Consumes | Jira request (Jira MCP), standards (wiki MCP), repo layout, `schemas/environment.schema.json`, `templates/environment/`, `modules/*/README.md`, `policies/standards.yaml` | PR diff, `validate` / `plan-result` checks, sticky comment `<!-- aidlc:rela-evidence -->` (JSON in `<!-- aidlc:data -->`), `rela-evidence-*` artifacts | RELA's approved artifact (go / conditions, **reviewed fingerprint per root**), merged commit, `<!-- aidlc:merge-plan -->` comment, `latest-stable.json` |
| Produces | `environments/<target>/<tier>/<name>/environment.yaml` + copied generic root files; PR with the template description | Risk score, go / no-go, evidence pack E1-E13, the fingerprint the Release Manager approved | Rollout plan (Tech Lead gate), `deploy.yml` dispatch, rollback decision, Jira close-out |
| Writes to GitHub | Branch `deploy/<ticket>-<id>` + PR, after `MR_ALLOWED` | Nothing (read-only) | `workflow_dispatch` of `deploy.yml`, after `DEPLOY_ALLOWED` |
| Never | merge, apply, edit `policies/`, `.github/`, `modules/` without a Platform change | approve, merge | apply locally, merge, push, bypass `localstack` approval |

**GitHub Actions vs DEPLOYA.** Actions owns deterministic execution: plan, policy evaluation, the
fingerprint comparison, waiting for G4, `terraform apply` of the saved plan, verification, drift check,
the evidence record. DEPLOYA owns decisions: which commit, whether the window and conditions allow it,
reading the result, deciding **rollback** (Actions never rolls back on its own), recording on Jira, and
declaring the environment live. Deployment logic exists once (`deploy.yml` + `scripts/ci/`); DEPLOYA
calls it with parameters and reads its result.

## 3. Jira invocation flow

| Step | POC (now) | Production target |
|---|---|---|
| Request | Jira issue (`ENV-nn` / `BUGBASH-nn`), or a request file passed with `--ref` (`docs/examples/ENV-30-request.md`) | Jira issue type *Environment Request* with mandatory fields matching `environment.schema.json` (tier, region, application, owner, cost centre, classification, expiry, capabilities) |
| Start IACA | Person runs `/deploy-engineering iac-policy --ticket ENV-30 --ref <request>` (WSL orchestrator) | Jira Automation on transition *Ready for provisioning* -> webhook -> `repository_dispatch` to an agent-runner workflow (on a runner that has the orchestrator) -> same command. Assessment §9 calls this "agent triggered from GitHub Actions". |
| Gate G1 | Orchestrator approval ticket (or `approve`) | Same, ticket-based |
| PR | IACA commits approved files, opens PR, comments the URL on Jira | Same |
| RELA | `/deploy-engineering release --ref <iaca artifact>` (or `--all` chain) after `plan.yml` finished | Triggered by the `plan.yml` summary job (`repository_dispatch`) |
| DEPLOYA | `/deploy-engineering deployment --ref <rela artifact>` after merge | Triggered by the merge-commit `plan.yml` run |
| Close-out | DEPLOYA comments the evidence record on Jira, transitions the request | Same, with the record linked as remote link |

## 4. GitHub artifact lifecycle

| Artifact | Written by | When | Location | Mutability |
|---|---|---|---|---|
| Environment spec `environment.yaml` | IACA (PR) | per request / change | `environments/<target>/<tier>/<name>/` | Git history (reviewed) |
| Generic root files | IACA copies template | new environment | same folder | CI enforces equality with `templates/environment/` |
| Modules, targets, policies, exceptions | Platform team (PR) | platform change | `modules/`, `targets/`, `policies/` | Git (CODEOWNERS) |
| PR plan evidence | `plan.yml` | every PR push | sticky PR comment + `rela-evidence-<root>` artifact (90 d) | comment updated per push; artifacts per run |
| Release approval | Release Manager | per PR head commit | `release-gate` job approval (environment `release`) | immutable run record |
| Merge-commit plan | `plan.yml` (push) | after merge | comment on merged PR + artifacts | immutable |
| Saved plan for apply | `deploy.yml` plan job | per deployment | `s3://<PLAN_BUCKET>/plans/<root>/run-<id>-<attempt>/tfplan` (SSE-KMS, expires after 7 d); sha256 in artifact `deploy-<run id>` | immutable, sha256 checked |
| Apply approval | Platform / ASD | per deployment | `localstack` environment approval | immutable |
| Terraform state | `terraform apply` | per apply | `s3://<STATE_BUCKET>/<root>/terraform.tfstate` + `.tflock` (versioned, SSE-KMS `alias/aidlc-tfstate`) | Terraform only; deletes only by the bootstrap role |
| Deployment record | `deploy.yml` apply job (evidence role) | per deployment | `s3://<EVIDENCE_BUCKET>/deployments/<root>/<ts>-run<id>.json`, `latest-stable.json`, artifact `evidence-<run id>` (90 d) | write-once (Object Lock, SSE-KMS `alias/aidlc-evidence`) |
| Account foundation | `bootstrap.yml` | once per target | `bootstrap/` -> `s3://<STATE_BUCKET>/bootstrap/terraform.tfstate` | Platform (bootstrap environment) |
| Runtime config / secrets | `modules/params` (spec `config`) | per environment | SSM `/<app>/<tier>[/<name>]/*` (String), Secrets Manager containers (own KMS key) | values of secrets: owner / rotation only |

## 5. Repository structure

**Decision: one IaC repository (`aidlc-localstack-iac`, restructured) + the existing service repository.**
No new repositories for the POC.

| Option for environment specs | Verdict |
|---|---|
| Dedicated environment/config repo (like the old `kube-config` / `kube-release` split) | Rejected for now. A request would need two coordinated PRs (spec + implementation) and two review gates for one change; the plan cannot be computed in the spec repo. Worth revisiting when several IaC repos or teams consume the same specs. |
| **Specs as version-controlled artifacts in the IaC repo, separated by directory and schema** | **Chosen.** One PR = one reviewable change with its plan; RELA reads one place. Separation is enforced: `environment.yaml` is the only per-environment input, validated against a JSON schema; Terraform per environment is a generic copy CI checks byte-for-byte. |
| Generated only by IACA from Jira, not stored | Rejected: violates "requirements are version controlled"; nothing to diff, review or roll back. |

Service release pinning stays in the service repo + artifact store (`release.json`), which is the
`kube-release` role. Not created: repos per environment, per module, or for plan/apply.

```
aidlc-localstack-iac/
├── environments/                          # one folder = one Terraform root = one state
│   └── <target>/<tier>/<name>/            # target = WHERE (localstack | aws-<acct>), tier/name from the spec
│       ├── environment.yaml               # WHAT (IACA)
│       ├── main.tf providers.tf variables.tf versions.tf outputs.tf   # generic (template copy)
│       └── .terraform.lock.hcl
│   localstack/shared/platform/            # artifact store, evidence bucket, smoke bucket
│   localstack/sandbox/inventory-service/  # ENV-21 runtime, composition: custom
├── modules/
│   ├── spec/          # spec contract: validation, naming, mandatory tags (no resources, no provider)
│   ├── environment/   # blueprint: capability -> building-block modules (the only HOW mapping)
│   ├── storage/       # S3 with PAB + encryption built in
│   └── network/ compute/ database/ iam/   # placeholders (README = intended interface)
├── targets/localstack/{backend.hcl,target.tfvars}   # per-target backend + provider settings
├── templates/environment/                 # what IACA copies for a new environment
├── schemas/environment.schema.json        # the WHAT contract
├── policies/terraform/*.rego, exceptions.yaml, standards.yaml
├── tests/environment/contract.tftest.hcl  # offline contract test run against every blueprint root
├── scripts/ci/                            # the only implementation of plan / verify / evidence
├── .github/workflows/{validate,plan,deploy}.yml, CODEOWNERS, pull_request_template.md
└── docs/
```

## 6. Terraform structure

* **WHAT vs HOW.** `environment.yaml` says *test environment, region, object storage "data", versioning*.
  `modules/spec` validates and normalises it (naming `<app>-<tier>-<component>-<region short>`,
  mandatory tags as provider `default_tags`). `modules/environment` maps each capability to a module.
  A spec cannot switch off encryption or public-access blocking: those are in `modules/storage`.
* **Roots.** Every root is the same five generic files. `module.spec` has no provider, so the provider
  block can take region and default tags from it without a cycle (verified).
* **Custom composition.** A root may set `composition: custom` and add its own `.tf` (inventory-service),
  keeping the generic `providers.tf` / `variables.tf`. It is the path for things no module covers yet,
  and the source to extract `modules/compute` from.
* **State.** One state object per root: key `<root path>/terraform.tfstate` in the target's bucket,
  passed by CI (`scripts/ci/tf-init.sh`), S3 lock file (`use_lockfile`). Never local, never in Git
  (`.gitignore` + `validate_repo.py`).
* **Targets.** `targets/<target>/backend.hcl` and `target.tfvars`. Real AWS = new target folder +
  runner label + OIDC role (`targets/README.md`); environment roots and modules do not change.
* **New capability** (e.g. database): implement `modules/database`, add one block to
  `modules/environment`, drop `database` from the reserved list in `modules/spec` and the schema, add a
  `verification` entry type. Existing specs are unaffected.

## 7. PR -> plan -> approval -> apply lifecycle

1. **IACA** writes the spec (+ template files), passes G1, opens PR from `deploy/<ticket>-<id>`.
2. **validate.yml** (GitHub-hosted): schema + layout + generic-file check, removed-root guard, fmt,
   module tests, root validate + offline contract test, policy unit tests.
3. **plan.yml** (self-hosted, LocalStack): per changed root, `tf-plan.sh` -> plan, **fingerprint**
   (sha256 of the normalised managed resource changes), `change-summary.json`, conftest (deny blocks),
   checkov (report). Sticky PR comment + artifacts. `plan-result` is the single required plan check.
4. **RELA** reads the PR and evidence, scores risk, records the fingerprint; **G2** = Release Manager
   approves the `release-gate` job (environment `release`). Any new commit re-runs plan and re-requests G2.
5. **Human merge** (required checks `validate`, `plan-result`, `release-gate` + CODEOWNERS review).
6. **plan.yml on main** plans the merge commit and comments on the merged PR whether each root's
   fingerprint still equals the reviewed one.
7. **DEPLOYA** plans the rollout; **G3** Tech Lead approves; `DEPLOY_ALLOWED`; DEPLOYA dispatches
   `deploy.yml` with `environment`, `git_sha` (merge commit), `expected_plan_fingerprint`, `agent_session`.
8. **deploy.yml plan job**: commit must be on `main`; plans with the same script; **refuses if the
   fingerprint differs** (verified locally: mismatch refused, match accepted).
9. **G4**: Platform / ASD approve the `localstack` environment after seeing the plan in the run summary.
10. **apply job**: checks the saved plan's sha256, applies exactly it (same provider lock), runs
    `verify_environment.py` (contract from the root's `verification` output), `verify-service.sh` (service
    roots), drift check, writes the evidence record, stores it, and fails the run unless LIVE.
11. **DEPLOYA** reads the record. LIVE -> Jira close-out. FAILED -> rollback below.

**Rollback** (DEPLOYA-owned): read `latest-stable.json` for the root, dispatch `deploy.yml` with
`reason=rollback`, `git_sha=<last stable commit>`, `rollback_of=<failed run>`; G4 still applies. Then the
bad change must be reverted on `main` by a revert PR (IACA / human), otherwise the next deployment from
`main` re-applies it. A brand-new environment has no stable state: its "rollback" is a decommission,
which is a human decision (section 11).

**Recover** (emulator wiped): `reason=recover` re-applies an already approved commit without a reviewed
fingerprint; G4 still applies. Order: platform -> `restore.yml` (service repo) -> inventory-service ->
other environments (`docs/local-platform.md`). One apply per root - the former double apply is gone.

## 8. Human gates

| Gate | Role | Decision | Where recorded | Enforced in GitHub by | POC | Production |
|---|---|---|---|---|---|---|
| G1 | Platform / ASD | IaC change and policy report are acceptable | Orchestrator gate on IACA (`MR_ALLOWED`) + PR review | CODEOWNERS + required review | one account holds all roles | team handles in CODEOWNERS, self-review prevented |
| G2 | Release Manager | release risk + evidence acceptable | RELA gate + `release-gate` approval | environment `release` required reviewer; required check | GitHub approval is the enforcement; orchestrator records it too | one decision: Jira approval ticket, mirrored by a check that reads it (no double approval) |
| G3 | Tech Lead | rollback plan and post-deploy checks | DEPLOYA gate (`DEPLOY_ALLOWED`) | not in GitHub (orchestrator only) | orchestrator only | optional environment `deploy-signoff` before `localstack` |
| G4 | Platform / ASD | apply this exact plan | `localstack` environment approval | environment required reviewer | yes | per-target environments (`aws-dev`, `aws-prod`) with different reviewers and wait timers |

Merge is a separate human action between G2 and G3. Branch protection details: `docs/github-setup.md`.

## 9. Evidence lifecycle

| Evidence | Source | Captured in |
|---|---|---|
| Jira request id | `environment.yaml metadata.request.ticket` -> planned output `environment.ticket` -> tag `Ticket` | change-summary, deployment record, every resource |
| IACA session | `metadata.request.iaca_session` | spec (Git) |
| PR number, author, reviews, merged by | GitHub API at deploy time | record `source.pull_request` |
| Commit SHA | `deploy.yml` input, checked on `main` | record `source.git_sha` |
| Terraform plan | `plan.txt`, fingerprint, counts, risk hints | PR artifacts, `deploy-<run>` artifact, record `plan` |
| CI results | check runs of the PR head commit | record `ci.pr_checks` |
| Policy results | conftest deny / warn (incl. exceptions in use), checkov | PR comment, artifacts, record `policy` |
| Approvals | `release-gate` approvals (G2), `localstack` approvals (G4); G1/G3 in the orchestrator | record `ci.release_gate`, `approvals.apply`; orchestrator `run-state.yaml` |
| Apply result, timestamps | `apply.json`, `apply.log` | record `apply`, artifact |
| Environment outputs | `terraform output -json` (non-sensitive only) | record `outputs` |
| Verification / readiness | `verification.json`, `service-verification.json`, drift | record `verification`, `service_verification`, `drift` |
| Rollback | `reason=rollback`, `rollback_of` | record of the rollback run |
| DEPLOYA execution id | `agent_session` input | record `agents` |

A lookup that fails is recorded as `{"unavailable": "<reason>"}`, never guessed. DEPLOYA also runs its
own `readiness_check.py --from-tfstate s3://aidlc-tfstate/<root>/terraform.tfstate` as an independent
check and links the record on Jira.

## 10. LocalStack POC scope

In scope: the platform root, the inventory-service runtime root (existing behaviour preserved), and one
new storage environment created through the full agent flow (`ENV-30`, `environments/localstack/test/orders`,
one S3 bucket). LocalStack licence is freemium: S3, IAM, STS, Lambda, Logs, SSM, KMS, DynamoDB, SQS,
SNS are usable; no RDS / ECS / ELB. Step-by-step: `docs/poc-runbook.md`.

## 11. Deferred to production

* Real AWS targets: state bucket + KMS bootstrap stack, OIDC roles (plan role read-only, apply role per
  target), runner per network zone, separate GitHub environments per target.
* Encryption / access of evidence: S3 Object Lock (WORM) on the evidence bucket; redacted plan JSON.
* Modules: network, compute (extract from inventory-service), database, iam.
* Decommission flow: explicit `decommission: true` in the spec -> destroy plan with DEL-01 exception ->
  G1-G4 -> remove folder. Deleting a folder is blocked today (`changed_roots.py`).
* Scheduled drift detection (nightly plan of every root, Jira issue on drift).
* Policy source sync with Confluence page versions (`policies/standards.yaml`), tflint, Infracost.
* Jira-triggered agents (section 3), Jira-backed G2 check, self-review prevention with real teams.
* Concurrency: one environment at a time per target today (`max-parallel: 1`, single runner).

## 12. Open questions and assumptions

1. **IACA cannot write `.terraform.lock.hcl`** (`manifest.yaml allowed_files`). New roots plan with
   provider versions resolved from `~> 6.0`; the lock used is saved and re-used for apply, and the plan
   warns. Proposal for the agent owners: allow `artifacts/iac/**/.terraform.lock.hcl`, or Platform
   commits it in a follow-up.
2. **Agent documents still say GitLab / MR** and DEPLOYA's lab state URI is `smoke/terraform.tfstate`.
   It becomes `s3://aidlc-tfstate/<root>/terraform.tfstate`. Agent-side text change, not done here.
3. **G2 double approval** in the POC (orchestrator + GitHub environment). Accepted for the POC.
4. **Provider pinned to aws 6.74.0** (proven on this LocalStack). During local rehearsal the moto
   emulator dropped tags sent in `CreateBucket`, so verification failed on tags there (correctly). The
   first LocalStack run must confirm tags; if LocalStack also drops them, pin the provider lower or
   accept a documented emulator exception.
5. One GitHub account holds every role: self-approval is possible and is recorded in the evidence.
6. The repo stays **public** (environment reviewers on the free plan); fork PRs never reach the
   self-hosted runner (`plan.yml` guard, `plan-result` fails them).
7. `aidlc-deploy-smoke` now gets encryption + PAB and loses its old meaning as an "insecure" sample
   for the readiness-check POC. Acceptable since state is empty; tell the readiness POC owner.
8. S3 bucket names are global on real AWS: the naming convention may need an account / org suffix.

## Validation performed

Locally in WSL (Terraform 1.17.3): `terraform fmt`, validate of both roots, module tests (7 pass),
offline contract test on the platform root, policy unit tests (11 pass, conftest v0.62.0),
`validate_repo.py` positive and negative (7 planted defects, 7 found). Against a throwaway moto emulator
on port 4599 (not LocalStack): bootstrap, platform plan/apply (11 resources), simulated IACA output
`ENV-30` detected as the only changed root, PR fingerprint == deploy fingerprint, wrong fingerprint
refused, inventory-service bootstrap mode planned 0 resources, evidence record written with GitHub
lookups marked unavailable. Not yet run: the workflows on GitHub and anything against LocalStack.
