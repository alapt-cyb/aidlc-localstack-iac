output "bucket" {
  description = "Bucket name."
  value       = aws_s3_bucket.this.bucket
}

output "arn" {
  description = "Bucket ARN."
  value       = aws_s3_bucket.this.arn
}

output "verification" {
  description = "What the post-apply verification (scripts/ci/verify_environment.py) must observe on the live bucket."
  value = {
    type = "s3_bucket"
    id   = var.bucket_name
    expect = {
      exists              = true
      versioning          = var.versioning ? "Enabled" : "Disabled"
      encryption          = var.kms_key_arn == null ? "AES256" : "aws:kms"
      public_access_block = true
    }
  }
}
