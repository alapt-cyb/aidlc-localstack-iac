# Agent contracts with this repository

How the existing deploy agents (`AIDLC_LTSA/deploy-engineering`) use this repository. Nothing here
changes an agent; it specifies the repository side of their existing contracts
(`agents/deploy/*/skill.md`, `workflows/deploy-engineering/references/mcp-layer.md`).

## IACA (iac-policy) - generates the environment change

**Reads** (source control MCP, read-only): `schemas/environment.schema.json`, `templates/environment/`,
`modules/*/README.md` (which capabilities exist), `policies/standards.yaml` and `policies/exceptions.yaml`,
existing `environments/**/environment.yaml` (reuse patterns, avoid name clashes).

**Decides**: target (POC: always `localstack`), tier and name (from the request), capabilities.
Never: CIDRs, account ids, sizes the request does not state (open question instead).

**Writes** under its output folder, mirroring repo paths (its `artifacts/iac/` contract):

```
artifacts/iac/environments/localstack/<tier>/<name>/environment.yaml
artifacts/iac/environments/localstack/<tier>/<name>/{main,providers,variables,versions,outputs}.tf   # verbatim copies of templates/environment/
```

`environment.yaml` must carry `metadata.request.ticket` and `metadata.request.iaca_session` (its session id).
Section 5 of its artifact predicts the controls in `policies/terraform/controls.rego` by id.
A needed exception is **requested in the PR description**, never added to `policies/exceptions.yaml`.

**After `MR_ALLOWED`**: branch `deploy/<ticket>-<first 8 of session uuid>`, commit exactly those files,
open the PR with `.github/pull_request_template.md` filled from its MR draft, comment the PR URL on Jira.

**Fails CI if**: the spec violates the schema, folder and `metadata` disagree, a generic file differs
from the template, a capability is not implemented, a policy denies, or a root folder is deleted.

## RELA (release) - reviews the change

**Waits for** `plan.yml` on the PR to finish (check `plan-result`).

**Reads**
* sticky comment with marker `<!-- aidlc:rela-evidence -->`; machine data in
  `<!-- aidlc:data {...} -->` (schema `aidlc.pr-evidence/v1`): per root `status`, `plan`, `fingerprint`,
  `ticket`, `counts`, `risk` (`iam_changes`, `stateful_deletes`, `public_exposure`), `deny`, `warn`
  (includes `EXCEPTION ... in use` lines);
* artifacts `rela-evidence-<root with / as __>`: `plan.txt`, `change-summary.json`, `conftest.json`,
  `checkov.txt`, `tfplan.sha256`, `terraform.lock.hcl`;
* check runs `validate`, `plan-result`, `plan (<root>)`.

Mapping to its evidence pack: E2 PR + reviews, E3 check runs, E4 `plan.txt` + **fingerprint**,
E5 conftest/checkov + exceptions, E13 rollback = revert PR + `deploy.yml reason=rollback`.

**Outputs** in its artifact: per root the **reviewed fingerprint**, go / go-with-conditions / no-go.
The Release Manager approves the RELA gate and the `release-gate` job (environment `release`).

## DEPLOYA (deployment) - deploys the approved Git state

**Reads**: merged PR, merge commit SHA, comment `<!-- aidlc:merge-plan -->` (does the merge-commit
plan equal the reviewed plan per root?), RELA's artifact, and for rollback
`s3://<EVIDENCE_BUCKET>/deployments/<root>/latest-stable.json` (`source.git_sha`), where
`EVIDENCE_BUCKET` is in `targets/<target>/ci.env` (`aidlc-deploy-evidence` on LocalStack, write-once).
Records written before the bootstrap stack existed are in the legacy bucket `aidlc-evidence`.
If the merge-plan comment says *differs*, stop: the change needs a fresh review.

**After `DEPLOY_ALLOWED`** (Tech Lead, G3) - one dispatch per root, in dependency order (platform first):

```bash
gh workflow run deploy.yml -R alapt-cyb/aidlc-localstack-iac --ref main \
  -f environment=environments/localstack/test/orders \
  -f git_sha=<full merge commit id (64 hex: this repo uses SHA-256)> \
  -f reason=deploy \
  -f expected_plan_fingerprint=<RELA reviewed fingerprint> \
  -f agent_session=<deploya execution id>
```

Then G4 (Platform / ASD) approves the `localstack` environment in the run. DEPLOYA waits for the run
(`gh run watch`), downloads artifact `evidence-<run id>` and reads `deployment-record.json`:

| `result` | DEPLOYA action |
|---|---|
| `LIVE` | optional `readiness_check.py --from-tfstate s3://aidlc-tfstate/<root>/terraform.tfstate`; comment the record on Jira; mark live |
| `FAILED` (apply / verification / drift) | per the Tech Lead-approved plan: dispatch `reason=rollback` with `git_sha` from `latest-stable.json` and `rollback_of=<run url>`; request a revert PR; record change failure; if not restored, incident for `/operations-engineering` |
| run failed in the plan job | nothing was applied: fingerprint mismatch, commit not on main, policy deny or plan error - report, no rollback |

DEPLOYA never applies locally and never approves the `localstack` environment.

## Custom roots: EC2 / VPC verification checks

A custom-composition root (`metadata.composition: custom`, for example a VPC with an EC2 instance on the
LocalStack sandbox) declares its checks in the `verification` output; `scripts/ci/verify_environment.py`
runs them read-only after apply. Check types and `expect` fields (ids are the resource ids):

| type | expect |
|---|---|
| `ec2_vpc` | `cidr_block`, `name` (state `available` is always checked) |
| `ec2_subnet` | `vpc_id`, `cidr_block`, `map_public_ip_on_launch`, `name` |
| `ec2_security_group` | `vpc_id`, `ingress` = the complete inbound set `[{protocol, from_port, to_port, cidr}]`, `name` |
| `ec2_instance` | `state` (default `running`), `instance_type`, `subnet_id`, `security_group_ids`, `no_public_ip`, `root_volume_encrypted`, `name` |

On the free LocalStack licence EC2 is an API mock: no VM runs, and the checks read the recorded state and
the configured volume flag. The root's `providers.tf` must equal `templates/environment/providers.tf`,
which routes `ec2` to the target endpoint. Policy controls IAT-NET-01, IAT-NET-02, IAT-ENC-01 and IAT-TAG-01
(`policies/terraform/controls.rego`) apply to every plan.
