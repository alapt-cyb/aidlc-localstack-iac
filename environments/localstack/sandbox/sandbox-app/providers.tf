# Provider configuration - identical in every environment root (CI checks it).
# Region and mandatory tags come from environment.yaml (module.spec); emulator settings and
# endpoints come from the target (targets/<target>/target.tfvars).

provider "aws" {
  region                      = module.spec.environment.region
  s3_use_path_style           = var.target.s3_use_path_style
  skip_credentials_validation = var.target.emulator
  skip_requesting_account_id  = var.target.emulator
  skip_metadata_api_check     = var.target.emulator
  skip_region_validation      = var.target.emulator

  # Every AWS service a module uses must be listed here, or an emulator target would call real AWS.
  dynamic "endpoints" {
    for_each = var.target.endpoint_url == null ? [] : [var.target.endpoint_url]
    content {
      s3             = endpoints.value
      lambda         = endpoints.value
      iam            = endpoints.value
      sts            = endpoints.value
      logs           = endpoints.value
      cloudwatch     = endpoints.value
      ssm            = endpoints.value
      secretsmanager = endpoints.value
      kms            = endpoints.value
      dynamodb       = endpoints.value
      ec2            = endpoints.value
      sqs            = endpoints.value
      sns            = endpoints.value
    }
  }

  default_tags {
    tags = module.spec.environment.tags
  }
}
