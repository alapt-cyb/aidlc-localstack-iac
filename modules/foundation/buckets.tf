# The three account-level stores. All: block public access, bucket-owner-enforced ownership,
# SSE-KMS with a customer-managed key (bucket key on), TLS-only bucket policy.

data "aws_caller_identity" "this" {}
data "aws_partition" "this" {}

locals {
  buckets = {
    state    = { name = var.state_bucket, key = aws_kms_key.tfstate.arn }
    plan     = { name = var.plan_bucket, key = aws_kms_key.tfstate.arn }
    evidence = { name = var.evidence_bucket, key = aws_kms_key.evidence.arn }
  }
  bucket_ids = {
    state    = aws_s3_bucket.state.id
    plan     = aws_s3_bucket.plan.id
    evidence = aws_s3_bucket.evidence.id
  }
  bucket_arns = {
    state    = aws_s3_bucket.state.arn
    plan     = aws_s3_bucket.plan.arn
    evidence = aws_s3_bucket.evidence.arn
  }
}

# --- state: versioned (previous versions = first recovery path), deletes only by break-glass ----

resource "aws_s3_bucket" "state" {
  bucket = var.state_bucket

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = var.state_noncurrent_days
    }
  }

  depends_on = [aws_s3_bucket_versioning.state]
}

# --- plan: short-lived, saved plans may hold sensitive values -----------------------------------

resource "aws_s3_bucket" "plan" {
  bucket = var.plan_bucket
}

resource "aws_s3_bucket_lifecycle_configuration" "plan" {
  bucket = aws_s3_bucket.plan.id

  rule {
    id     = "expire-saved-plans"
    status = "Enabled"
    filter {}
    expiration {
      days = var.plan_retention_days
    }
  }
}

# --- evidence: write once (Object Lock), versioned ------------------------------------------------

resource "aws_s3_bucket" "evidence" {
  bucket              = var.evidence_bucket
  object_lock_enabled = true

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "evidence" {
  bucket = aws_s3_bucket.evidence.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_object_lock_configuration" "evidence" {
  bucket = aws_s3_bucket.evidence.id

  rule {
    default_retention {
      mode = var.evidence_retention.mode
      days = var.evidence_retention.days
    }
  }

  depends_on = [aws_s3_bucket_versioning.evidence]
}

# --- baseline on all three ----------------------------------------------------------------------

resource "aws_s3_bucket_public_access_block" "this" {
  for_each = local.bucket_ids

  bucket                  = each.value
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = local.bucket_ids

  bucket = each.value
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = local.bucket_ids

  bucket = each.value
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = local.buckets[each.key].key
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_policy" "this" {
  for_each = local.bucket_ids

  bucket = each.value
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [{
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [local.bucket_arns[each.key], "${local.bucket_arns[each.key]}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      }],
      # State: only break-glass may delete or rewrite history. Lock files (*.tflock) stay
      # deletable, because Terraform's S3 lock (use_lockfile) removes its lock after every run.
      each.key != "state" ? [] : [{
        Sid         = "DenyStateDeletionExceptBreakGlass"
        Effect      = "Deny"
        Principal   = "*"
        Action      = ["s3:DeleteObject", "s3:DeleteObjectVersion", "s3:PutLifecycleConfiguration", "s3:PutBucketVersioning"]
        NotResource = ["${local.bucket_arns[each.key]}/*.tflock"]
        Condition   = { ArnNotLike = { "aws:PrincipalArn" = [aws_iam_role.bootstrap.arn] } }
      }],
    )
  })

  # Last: once this policy exists, only the bootstrap role may change versioning or lifecycle.
  depends_on = [
    aws_s3_bucket_public_access_block.this,
    aws_s3_bucket_versioning.state,
    aws_s3_bucket_lifecycle_configuration.state,
  ]
}
