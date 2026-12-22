# terraform test - modules/params (mocked provider, no network)

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-1" }
  }
}

variables {
  path_prefix = "/orders/test"
  kms_alias   = "alias/orders-test-config"
  parameters  = { LOG_LEVEL = "INFO", "storage/exports/bucket" = "orders-test-exports-use1" }
  secrets     = [{ name = "db-password" }]
}

run "config_and_secret_containers" {
  command = apply # mocked provider: offline

  assert {
    condition     = aws_ssm_parameter.this["LOG_LEVEL"].name == "/orders/test/LOG_LEVEL" && aws_ssm_parameter.this["LOG_LEVEL"].type == "String"
    error_message = "Parameters must be String parameters under the environment path."
  }
  assert {
    condition     = aws_ssm_parameter.this["storage/exports/bucket"].name == "/orders/test/storage/exports/bucket"
    error_message = "Grouped keys must keep their path."
  }
  assert {
    condition     = aws_secretsmanager_secret.this["db-password"].name == "/orders/test/db-password" && aws_secretsmanager_secret.this["db-password"].recovery_window_in_days == 30
    error_message = "Secret container name or recovery window wrong."
  }
  assert {
    condition     = aws_kms_key.this[0].enable_key_rotation && aws_kms_alias.this[0].name == "alias/orders-test-config"
    error_message = "Secrets need their own rotating key."
  }
  assert {
    condition     = length([for c in output.verification : c if c.type == "secretsmanager_secret"]) == 1 && length([for c in output.verification : c if c.type == "ssm_parameter"]) == 2
    error_message = "Every parameter and secret needs a verification check."
  }
  assert {
    condition     = strcontains(output.read_policy_json, "parameter/orders/test")
    error_message = "The runtime read policy must be scoped to the environment path."
  }
}

run "no_key_without_secrets" {
  command = plan
  variables {
    secrets = []
  }
  assert {
    condition     = length(aws_kms_key.this) == 0 && output.kms_key_arn == null
    error_message = "No KMS key is needed without secrets."
  }
}

run "secret_looking_parameter_rejected" {
  command = plan
  variables {
    parameters = { DB_PASSWORD = "hunter2" }
  }
  expect_failures = [var.parameters]
}
