# GitHub settings this design relies on

Settings, not code: apply them once per repository (`gh` authenticated as a repository admin).
They are what makes the human gates enforceable rather than conventions.

## Environments

| Environment | Gate | Required reviewers (POC -> production) | Used by |
|---|---|---|---|
| `release` | G2 Release Manager | `alapt-cyb` -> Release Manager team | `plan.yml` job `release-gate` |
| `localstack` | G4 Platform / ASD | `alapt-cyb` (exists) -> Platform / ASD team | `deploy.yml` job `apply` |

```bash
R=alapt-cyb/aidlc-localstack-iac
REVIEWER_ID=$(gh api users/alapt-cyb --jq .id)

# release: the gate job runs on pull request refs, so no branch restriction.
gh api -X PUT repos/$R/environments/release --input - <<EOF
{"reviewers":[{"type":"User","id":$REVIEWER_ID}],"prevent_self_review":false,"deployment_branch_policy":null}
EOF

# localstack: deployments only from main.
gh api -X PUT repos/$R/environments/localstack --input - <<EOF
{"reviewers":[{"type":"User","id":$REVIEWER_ID}],"prevent_self_review":false,
 "deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}
EOF
gh api -X POST repos/$R/environments/localstack/deployment-branch-policies -f name=main -f type=branch
```

Production: `prevent_self_review: true` and team reviewers, so the author of a change cannot approve it.

## Branch protection on `main`

```bash
gh api -X PUT repos/$R/branches/main/protection --input - <<'EOF'
{
  "required_status_checks": {"strict": true, "contexts": ["validate", "plan-result", "release-gate"]},
  "enforce_admins": false,
  "required_pull_request_reviews": {"required_approving_review_count": 1, "require_code_owner_reviews": true,
                                    "dismiss_stale_reviews": true},
  "restrictions": null,
  "allow_force_pushes": false,
  "allow_deletions": false
}
EOF
```

* `release-gate` and `plan-result` are reported as *skipped* / *success* for documentation-only PRs, so
  they do not block them.
* POC with one account: GitHub does not let an author approve their own PR. Either merge as admin
  (`enforce_admins: false`, recorded in the evidence) or use a second account as reviewer.

## Runner

The existing runner `wsl-aidlc-localstack-iac` (labels `self-hosted, linux, x64, aidlc-localstack`)
serves this repository; it needs `terraform`, `jq`, `aws`, `python3`, `curl` and Docker access (conftest
and checkov images). Nothing changes on it.

## Actions permissions

Default `GITHUB_TOKEN` permissions: read. The workflows request what they need per job
(`pull-requests: write` only for the evidence comment; `actions: read` to read approvals).
