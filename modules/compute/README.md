# modules/compute - PLACEHOLDER (not implemented)

Reserved for `capabilities.compute`. Intended to cover the runtimes the platform supports:
Lambda functions first (the `inventory-service` custom root in
`environments/localstack/sandbox/inventory-service/` is the reference implementation to extract
from), then ECS/EC2 on real AWS (not in the LocalStack freemium licence).

Intended spec fields: `compute[].name`, `runtime` (`lambda-java21`, ...), `memory_mb`, `timeout_s`,
`artifact` (release reference in the artifact store - the *service* repo owns versions, the
environment only declares the runtime), `exposure`.
