# terraform test - modules/storage with a mocked AWS provider (no network, no LocalStack)

mock_provider "aws" {}

variables {
  bucket_name = "orders-test-data-use1"
}

run "secure_defaults" {
  command = plan

  assert {
    condition = (
      aws_s3_bucket_public_access_block.this.block_public_acls &&
      aws_s3_bucket_public_access_block.this.block_public_policy &&
      aws_s3_bucket_public_access_block.this.ignore_public_acls &&
      aws_s3_bucket_public_access_block.this.restrict_public_buckets
    )
    error_message = "Block public access must be fully on."
  }
  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "Default encryption must be SSE-S3 when no KMS key is given."
  }
  assert {
    condition     = length(aws_s3_bucket_versioning.this) == 1 && aws_s3_bucket.this.force_destroy == false
    error_message = "Versioning must default on and force_destroy off."
  }
  assert {
    condition     = output.verification.expect.versioning == "Enabled" && output.verification.expect.public_access_block
    error_message = "Verification contract does not match the configuration."
  }
}

run "kms_and_no_versioning" {
  command = plan
  variables {
    versioning  = false
    kms_key_arn = "arn:aws:kms:us-east-1:000000000000:key/11111111-2222-3333-4444-555555555555"
  }

  assert {
    condition     = length(aws_s3_bucket_versioning.this) == 0 && output.verification.expect.encryption == "aws:kms"
    error_message = "KMS / versioning options not honoured."
  }
}

run "invalid_bucket_name_rejected" {
  command = plan
  variables {
    bucket_name = "Not_A_Bucket"
  }
  expect_failures = [var.bucket_name]
}
