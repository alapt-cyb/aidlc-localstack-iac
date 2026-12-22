output "environment" {
  description = "Identity and traceability of this environment (evidence)."
  value = {
    name   = module.spec.environment.name
    tier   = module.spec.environment.tier
    region = module.spec.environment.region
    ticket = module.spec.environment.ticket
    target = var.target.name
  }
}

output "storage" {
  description = "Buckets by component name."
  value       = module.environment.storage
}

output "config" {
  description = "Runtime configuration (Parameter Store path, parameter names, secret ARNs, runtime read policy). null without the config capability."
  value       = module.environment.config
}

output "verification" {
  description = "Post-apply verification contract (aidlc.verification/v1)."
  value       = module.environment.verification
}
