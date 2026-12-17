# ENV-30 - Test environment for the orders team (sample environment request)

Jira-shaped request for the POC. Use it as the IACA input when the request does not come from Jira:
`/deploy-engineering iac-policy --ticket ENV-30 --ref <absolute path to this file>`.
With Jira, create an issue with the same fields and pass only `--ticket`.

| Field | Value |
|---|---|
| Summary | Test environment for orders: object storage for order exports |
| Requested by | team-orders |
| Application | orders |
| Environment tier | test |
| Region | us-east-1 (LocalStack sandbox) |
| Services needed | Object storage for order export files, keep previous versions of each file |
| Data classification | internal |
| Network exposure | none (no public access) |
| Owner | team-orders |
| Cost centre | CC-1001 |
| Expiry date | 2027-03-31 |

## Acceptance

* One private, encrypted bucket for exports, versioning on.
* Mandatory tags including the ticket.
* Evidence of plan, policy result, approvals, apply and verification attached to this ticket.

## Expected IACA output (for the reviewer's reference)

`environments/localstack/test/orders/environment.yaml` with `capabilities.storage: [{name: exports, versioning: true}]`
plus the five generic root files; plan: 4 to add (bucket, public access block, encryption, versioning),
0 to change, 0 to destroy; bucket `orders-test-exports-use1`; policy: 0 deny.
