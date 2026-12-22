# Partial S3 backend configuration for the LocalStack target.
# The state key is NOT here: CI passes key=<root path>/terraform.tfstate, so every environment
# root has its own state object in the same bucket.
# The bucket is created by bootstrap/ (bootstrap.yml): versioned, SSE-KMS alias/aidlc-tfstate by bucket
# default encryption, so no kms_key_id is needed here. An AWS target also sets kms_key_id explicitly.
bucket                      = "aidlc-tfstate"
region                      = "us-east-1"
use_lockfile                = true
use_path_style              = true
skip_credentials_validation = true
skip_requesting_account_id  = true
skip_metadata_api_check     = true
skip_region_validation      = true
endpoints = {
  s3 = "http://127.0.0.1:4566"
}
