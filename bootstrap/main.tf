# bootstrap/ - the account foundation of ONE target (modules/foundation): state bucket, KMS keys,
# plan bucket, write-once evidence store, GitHub OIDC CI roles.
#
# Not an environment root: it holds the bucket every root's state lives in, so it is planned and
# applied only by .github/workflows/bootstrap.yml (scripts/ci/bootstrap.sh), behind the target's
# bootstrap GitHub environment. Its own state: <STATE_BUCKET>/bootstrap/terraform.tfstate
# (on a fresh target it starts in a local state file and is migrated into the bucket it creates).
#
# Inputs: targets/<target>/target.tfvars (provider), targets/<target>/bootstrap.tfvars (settings),
# bucket names from targets/<target>/ci.env (passed by bootstrap.sh so they have one source).

module "foundation" {
  source = "../modules/foundation"

  state_bucket             = var.state_bucket
  plan_bucket              = var.plan_bucket
  evidence_bucket          = var.evidence_bucket
  name_prefix              = var.name_prefix
  github                   = var.github
  create_oidc_provider     = var.create_oidc_provider
  evidence_retention       = var.evidence_retention
  evidence_reader_arns     = var.evidence_reader_arns
  state_noncurrent_days    = var.state_noncurrent_days
  plan_retention_days      = var.plan_retention_days
  kms_deletion_window_days = var.kms_deletion_window_days
}
