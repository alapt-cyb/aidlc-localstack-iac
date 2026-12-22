# Contract test run against EVERY blueprint environment root, offline (mocked AWS provider, no
# backend, no LocalStack). Run from the root folder:
#   terraform init -backend=false && terraform test -test-directory=../../../../tests/environment
# It proves the spec parses, the blueprint composes and the security baseline holds before any plan
# against a real target.

mock_provider "aws" {}

variables {
  target = {
    name              = "contract-test"
    emulator          = true
    endpoint_url      = "http://127.0.0.1:4566"
    s3_use_path_style = true
  }
}

run "spec_composes_with_security_baseline" {
  command = plan

  assert {
    condition     = output.verification.schema == "aidlc.verification/v1"
    error_message = "Root does not expose the verification contract."
  }

  assert {
    condition     = alltrue([for c in output.verification.checks : c.expect.public_access_block && contains(["AES256", "aws:kms"], c.expect.encryption) if c.type == "s3_bucket"])
    error_message = "Every bucket must have block-public-access and encryption."
  }

  assert {
    condition     = alltrue([for c in output.verification.checks : c.expect.tags.Ticket == output.environment.ticket if c.type == "s3_bucket"])
    error_message = "Every resource must carry the request ticket tag."
  }

  assert {
    condition     = length([for c in output.verification.checks : c if c.type == "s3_bucket"]) == length(output.storage)
    error_message = "Every storage component must have a verification check."
  }

  assert {
    condition = output.config == null ? true : (
      length([for c in output.verification.checks : c if c.type == "ssm_parameter"]) == length(output.config.parameters) &&
      length([for c in output.verification.checks : c if c.type == "secretsmanager_secret"]) == length(output.config.secrets)
    )
    error_message = "Every configuration parameter and secret must have a verification check."
  }
}
