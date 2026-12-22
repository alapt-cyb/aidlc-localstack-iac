output "buckets" {
  description = "Account-level stores."
  value = {
    state    = aws_s3_bucket.state.bucket
    plan     = aws_s3_bucket.plan.bucket
    evidence = aws_s3_bucket.evidence.bucket
  }
}

output "kms" {
  description = "Customer-managed keys (alias => ARN)."
  value = {
    (aws_kms_alias.tfstate.name)  = aws_kms_key.tfstate.arn
    (aws_kms_alias.evidence.name) = aws_kms_key.evidence.arn
  }
}

output "ci_roles" {
  description = "Role ARNs for targets/<target>/ci.env (PLAN_ROLE_ARN, APPLY_ROLE_ARN, EVIDENCE_ROLE_ARN, BOOTSTRAP_ROLE_ARN)."
  value = {
    plan      = aws_iam_role.plan.arn
    apply     = aws_iam_role.apply.arn
    evidence  = aws_iam_role.evidence.arn
    bootstrap = aws_iam_role.bootstrap.arn
  }
}

output "verification" {
  description = "Post-apply verification contract (aidlc.verification/v1) for scripts/ci/verify_environment.py."
  value = {
    schema      = "aidlc.verification/v1"
    environment = "bootstrap"
    tier        = "shared"
    ticket      = "none"
    region      = null
    checks = concat(
      [for k, b in local.buckets : {
        type = "s3_bucket"
        id   = b.name
        expect = merge(
          { exists = true, versioning = k == "plan" ? "Disabled" : "Enabled", encryption = "aws:kms", public_access_block = true },
          k == "evidence" ? { object_lock = var.evidence_retention.mode } : {},
        )
      }],
      [for a in [aws_kms_alias.tfstate.name, aws_kms_alias.evidence.name] : {
        type   = "kms_key"
        id     = a
        expect = { exists = true, rotation = true }
      }],
    )
  }
}
