# modules/network - PLACEHOLDER (not implemented)

Reserved for the `capabilities.network` key of `environment.yaml`. `modules/spec` rejects a spec that
requests it until this module exists, so no environment can depend on it by accident.

Intended interface (to be confirmed with Platform / ASD when the first real request needs it):

| Spec field (WHAT) | Meaning |
|---|---|
| `network.exposure` | `private` (default) or `public-ingress` (needs a policy exception) |
| `network.cidr` | Allocated by the platform IPAM, **never** chosen by IACA (terraform-standards: never invent CIDRs) |
| `network.az_count` | 1 for non-production, 2-3 for production |

Outputs the blueprint will pass on: `vpc_id`, `private_subnet_ids`, `public_subnet_ids`.
LocalStack note: VPC/subnet APIs are emulated (no real traffic); verification can only check existence.
