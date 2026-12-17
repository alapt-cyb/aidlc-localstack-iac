# Partial S3 backend configuration for the LocalStack target.
# The state key is NOT here: CI passes key=<root path>/terraform.tfstate, so every environment
# root has its own state object in the same bucket.
# The bucket is created outside Terraform by ~/platform/bin/localstack-reset.sh (bootstrap).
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
