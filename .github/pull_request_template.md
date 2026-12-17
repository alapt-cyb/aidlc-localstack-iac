<!-- IACA fills this from its merge request draft (iac-policy artifact section 6). -->
## Request
- Jira: <!-- ENV-123 + link -->
- IACA session: <!-- <TICKET>-DP-<uuid> -->
- Environment root(s): <!-- environments/<target>/<tier>/<name> -->

## Change
<!-- What the environment needs (environment.yaml) and how it is implemented (modules used). -->

## Expected plan shape
<!-- resources to add / change / destroy; any stateful delete or replace MUST be called out. -->

## Standards and policy
<!-- predicted policy result per control id (S3-01, ENC-01, TAG-01, DEL-01, EXP-01, IAM-01);
     requested exceptions with justification and expiry. CI's plan job is authoritative. -->

## Rollback
Revert this PR and redeploy the previous stable commit (deploy.yml reason=rollback).

## Gates
- [ ] G1 Platform / ASD code review (CODEOWNERS)
- [ ] CI: validate, plan-result green; plan evidence comment present (RELA input)
- [ ] G2 Release Manager: `release-gate` approved
- Merge, then DEPLOYA: G3 Tech Lead (orchestrator) -> deploy.yml -> G4 Platform / ASD (`localstack` environment)
