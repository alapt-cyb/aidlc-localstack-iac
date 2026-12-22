output "buckets" {
  description = "State, plan and evidence buckets (must equal targets/<target>/ci.env)."
  value       = module.foundation.buckets
}

output "kms" {
  description = "Customer-managed keys."
  value       = module.foundation.kms
}

output "ci_roles" {
  description = "Role ARNs to put in targets/<target>/ci.env."
  value       = module.foundation.ci_roles
}

output "verification" {
  description = "Post-apply verification contract (aidlc.verification/v1)."
  value       = module.foundation.verification
}
