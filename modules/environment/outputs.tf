output "storage" {
  description = "Buckets by component name."
  value       = { for k, m in module.storage : k => { bucket = m.bucket, arn = m.arn } }
}

output "verification" {
  description = "Post-apply verification contract (schema aidlc.verification/v1) consumed by scripts/ci/verify_environment.py and by DEPLOYA."
  value = {
    schema      = "aidlc.verification/v1"
    environment = var.environment.name
    tier        = var.environment.tier
    ticket      = var.environment.ticket
    region      = var.environment.region
    checks = [
      for k, m in module.storage : merge(m.verification, {
        expect = merge(m.verification.expect, {
          tags = {
            Ticket      = var.environment.tags.Ticket
            Environment = var.environment.tags.Environment
            Component   = k
          }
        })
      })
    ]
  }
}
