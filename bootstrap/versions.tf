terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial configuration: scripts/ci/bootstrap.sh adds targets/<target>/backend.hcl and
  # key=bootstrap/terraform.tfstate (or a temporary local backend on a fresh target).
  backend "s3" {}
}
