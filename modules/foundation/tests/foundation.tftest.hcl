# terraform test - modules/foundation (mocked provider, no network)

mock_provider "aws" {
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::mock-bucket" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-east-1:111122223333:key/mock" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111122223333:role/mock" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  state_bucket    = "acme-tfstate"
  plan_bucket     = "acme-tfplans"
  evidence_bucket = "acme-evidence"
  github = {
    repository            = "acme/iac"
    apply_environments    = ["apply-prod"]
    bootstrap_environment = "bootstrap-prod"
  }
}

run "secure_defaults" {
  command = plan

  assert {
    condition     = aws_s3_bucket.evidence.object_lock_enabled == true && aws_s3_bucket_object_lock_configuration.evidence.rule[0].default_retention[0].mode == "GOVERNANCE"
    error_message = "The evidence store must be write-once (Object Lock with a default retention)."
  }
  assert {
    condition     = aws_kms_key.tfstate.enable_key_rotation && aws_kms_key.evidence.enable_key_rotation
    error_message = "Customer-managed keys must rotate."
  }
  assert {
    condition     = alltrue([for k, s in aws_s3_bucket_server_side_encryption_configuration.this : one(one(s.rule).apply_server_side_encryption_by_default).sse_algorithm == "aws:kms"])
    error_message = "State, plan and evidence buckets must use SSE-KMS."
  }
  assert {
    condition     = alltrue([for k, p in aws_s3_bucket_public_access_block.this : p.block_public_acls && p.block_public_policy && p.ignore_public_acls && p.restrict_public_buckets])
    error_message = "Every foundation bucket must block public access."
  }
  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.plan.rule[0].expiration[0].days == 7
    error_message = "Saved plans must expire."
  }
}

run "trust_is_pinned_to_repo_and_gate" {
  command = apply # mocked provider: offline

  assert {
    condition     = toset(one([for c in data.aws_iam_policy_document.trust["apply"].statement[0].condition : c.values if c.variable == "token.actions.githubusercontent.com:sub"])) == toset(["repo:acme/iac:environment:apply-prod"])
    error_message = "The apply role must trust only jobs in the gated GitHub environment."
  }
  assert {
    condition     = contains(one([for c in data.aws_iam_policy_document.trust["plan"].statement[0].condition : c.values if c.variable == "token.actions.githubusercontent.com:sub"]), "repo:acme/iac:pull_request")
    error_message = "The plan role must be usable from pull requests."
  }
  assert {
    condition     = strcontains(aws_iam_role_policy.apply.policy, "secretsmanager:GetSecretValue") && strcontains(aws_iam_role_policy.plan.policy, "secretsmanager:GetSecretValue")
    error_message = "CI roles must be denied secret values."
  }
}

run "compliance_mode_for_production" {
  command = plan
  variables {
    evidence_retention = { mode = "COMPLIANCE", days = 2555 }
  }
  assert {
    condition     = aws_s3_bucket_object_lock_configuration.evidence.rule[0].default_retention[0].days == 2555
    error_message = "Retention settings not applied."
  }
}

run "bad_retention_mode_rejected" {
  command = plan
  variables {
    evidence_retention = { mode = "WHATEVER", days = 1 }
  }
  expect_failures = [var.evidence_retention]
}
