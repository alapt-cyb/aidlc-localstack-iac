terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    external = {
      source  = "hashicorp/external"
      version = "~> 2.3"
    }
  }

  backend "s3" {
    bucket                      = "aidlc-tfstate"
    key                         = "smoke/terraform.tfstate"
    region                      = "us-east-1"
    use_lockfile                = true
    use_path_style              = true
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true

    endpoints = {
      s3 = "http://127.0.0.1:4566"
    }
  }
}

# Every AWS service this repository uses must point at LocalStack. A service missing here
# would be called on real AWS (and fail on the dummy credentials).
# LocalStack licence is freemium: no ECS, ECR, ELB, RDS or Auto Scaling; EC2 is API-only.
provider "aws" {
  region                      = "us-east-1"
  s3_use_path_style           = true
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true

  endpoints {
    s3         = "http://127.0.0.1:4566"
    lambda     = "http://127.0.0.1:4566"
    iam        = "http://127.0.0.1:4566"
    sts        = "http://127.0.0.1:4566"
    logs       = "http://127.0.0.1:4566"
    cloudwatch = "http://127.0.0.1:4566"
    ssm        = "http://127.0.0.1:4566"
  }
}

resource "aws_s3_bucket" "smoke" {
  bucket = "aidlc-deploy-smoke"

  tags = {
    Environment = "localstack"
  }
}
