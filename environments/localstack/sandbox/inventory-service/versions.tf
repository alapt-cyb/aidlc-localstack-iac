terraform {
  required_version = ">= 1.10.0"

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

  # Partial configuration: CI adds targets/<target>/backend.hcl and key=<root path>/terraform.tfstate.
  backend "s3" {}
}
