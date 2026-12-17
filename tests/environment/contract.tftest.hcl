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
    condition     = alltrue([for c in output.verification.checks : c.expect.public_access_block && contains(["AES256", "aws:kms"], c.expect.encryption)])
    error_message = "Every bucket must have block-public-access and encryption."
  }

  assert {
    condition     = alltrue([for c in output.verification.checks : c.expect.tags.Ticket == output.environment.ticket])
    error_message = "Every resource must carry the request ticket tag."
  }

  assert {
    condition     = length(output.verification.checks) == length(output.storage)
    error_message = "Every storage component must have a verification check."
  }
}
