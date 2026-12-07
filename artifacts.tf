# Release artifact store (platform-owned).
# Application pipelines upload immutable, versioned build outputs here, for example
#   s3://aidlc-artifacts/inventory-service/<version>/inventory-service-<version>.jar
#   s3://aidlc-artifacts/inventory-service/<version>/inventory-service-<version>.jar.sha256
# Deployments reference an exact key. A release never overwrites an existing key.

resource "aws_s3_bucket" "artifacts" {
  bucket = "aidlc-artifacts"

  tags = {
    Environment = "localstack"
    Purpose     = "release-artifacts"
    Owner       = "platform"
  }
}

resource "aws_s3_bucket_versioning" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

output "artifacts_bucket" {
  description = "Bucket that application pipelines upload release artifacts to"
  value       = aws_s3_bucket.artifacts.bucket
}
