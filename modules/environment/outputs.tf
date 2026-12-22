output "storage" {
  description = "Buckets by component name."
  value       = { for k, m in module.storage : k => { bucket = m.bucket, arn = m.arn } }
}

output "config" {
  description = "Runtime configuration: Parameter Store path, parameter names, secret ARNs, runtime read policy. null without the config capability."
  value = length(module.params) == 0 ? null : {
    path_prefix      = module.params[0].path_prefix
    parameters       = module.params[0].parameters
    secrets          = module.params[0].secrets
    kms_key_arn      = module.params[0].kms_key_arn
    read_policy_json = module.params[0].read_policy_json
  }
}

output "verification" {
  description = "Post-apply verification contract (schema aidlc.verification/v1) consumed by scripts/ci/verify_environment.py and by DEPLOYA."
  value = {
    schema      = "aidlc.verification/v1"
    environment = var.environment.name
    tier        = var.environment.tier
    ticket      = var.environment.ticket
    region      = var.environment.region
    checks = concat(
      [
        for k, m in module.storage : merge(m.verification, {
          expect = merge(m.verification.expect, {
            tags = {
              Ticket      = var.environment.tags.Ticket
              Environment = var.environment.tags.Environment
              Component   = k
            }
          })
        })
      ],
      flatten([for p in module.params : p.verification]),
    )
  }
}
