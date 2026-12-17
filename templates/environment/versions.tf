terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial configuration: CI adds targets/<target>/backend.hcl and key=<root path>/terraform.tfstate.
  # Never a local backend, never state in Git.
  backend "s3" {}
}
