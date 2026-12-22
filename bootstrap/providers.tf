provider "aws" {
  region                      = var.region
  s3_use_path_style           = var.target.s3_use_path_style
  skip_credentials_validation = var.target.emulator
  skip_requesting_account_id  = var.target.emulator
  skip_metadata_api_check     = var.target.emulator
  skip_region_validation      = var.target.emulator

  # Every AWS service the foundation uses, so an emulator target never calls real AWS.
  dynamic "endpoints" {
    for_each = var.target.endpoint_url == null ? [] : [var.target.endpoint_url]
    content {
      s3  = endpoints.value
      kms = endpoints.value
      iam = endpoints.value
      sts = endpoints.value
    }
  }

  default_tags {
    tags = var.tags
  }
}
