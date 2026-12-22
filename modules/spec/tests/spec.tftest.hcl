# terraform test - modules/spec (no provider, no network)

variables {
  spec = {
    apiVersion = "aidlc.platform/v1"
    kind       = "Environment"
    metadata = {
      name                = "orders"
      tier                = "test"
      application         = "orders"
      owner               = "team-orders"
      cost_centre         = "CC-1001"
      data_classification = "internal"
      expiry_date         = "2027-06-30"
      request             = { ticket = "ENV-30" }
    }
    region       = "ap-south-1"
    capabilities = { storage = [{ name = "data" }] }
  }
}

run "valid_spec_is_normalised" {
  command = plan

  assert {
    condition     = output.environment.capabilities.storage[0].bucket_name == "orders-test-data-aps1"
    error_message = "Naming convention <app>-<env>-<component>-<region-short> not applied."
  }
  assert {
    condition     = output.environment.capabilities.storage[0].versioning == true && output.environment.capabilities.storage[0].force_destroy == false
    error_message = "Secure defaults (versioning on, force_destroy off) not applied."
  }
  assert {
    condition     = output.environment.tags.Ticket == "ENV-30" && output.environment.tags.ExpiryDate == "2027-06-30" && output.environment.tags.ManagedBy == "terraform"
    error_message = "Mandatory tags not derived from the spec."
  }
}

run "missing_expiry_on_test_tier_is_rejected" {
  command = plan
  variables {
    spec = {
      apiVersion = "aidlc.platform/v1"
      kind       = "Environment"
      metadata = {
        name        = "orders", tier = "test", application = "orders", owner = "team-orders",
        cost_centre = "CC-1001", data_classification = "internal", request = { ticket = "ENV-30" }
      }
      region = "us-east-1"
    }
  }
  expect_failures = [var.spec]
}

run "unimplemented_capability_is_rejected" {
  command = plan
  variables {
    spec = {
      apiVersion = "aidlc.platform/v1"
      kind       = "Environment"
      metadata = {
        name        = "orders", tier = "test", application = "orders", owner = "team-orders",
        cost_centre = "CC-1001", data_classification = "internal", expiry_date = "2027-06-30",
        request     = { ticket = "ENV-30" }
      }
      region       = "us-east-1"
      capabilities = { database = { engine = "postgres" } }
    }
  }
  expect_failures = [var.spec]
}

run "shared_tier_needs_no_ticket_or_expiry" {
  command = plan
  variables {
    spec = {
      apiVersion = "aidlc.platform/v1"
      kind       = "Environment"
      metadata = {
        name        = "platform", tier = "shared", application = "aidlc", owner = "platform",
        cost_centre = "platform", data_classification = "internal"
      }
      region       = "us-east-1"
      capabilities = { storage = [{ name = "artifacts", name_override = "aidlc-artifacts" }] }
    }
  }
  assert {
    condition     = output.environment.capabilities.storage[0].bucket_name == "aidlc-artifacts" && output.environment.tags.Ticket == "none"
    error_message = "name_override or shared-tier defaults not honoured."
  }
}

run "config_capability_is_normalised" {
  command = plan
  variables {
    spec = {
      apiVersion = "aidlc.platform/v1"
      kind       = "Environment"
      metadata = {
        name        = "exports", tier = "test", application = "orders", owner = "team-orders",
        cost_centre = "CC-1001", data_classification = "internal", expiry_date = "2027-06-30",
        request     = { ticket = "ENV-30" }
      }
      region = "us-east-1"
      capabilities = {
        config = {
          parameters = { LOG_LEVEL = "INFO", BATCH_SIZE = 500 }
          secrets    = [{ name = "db-password" }]
        }
      }
    }
  }
  assert {
    condition     = output.environment.capabilities.config.path_prefix == "/orders/test/exports" && output.environment.capabilities.config.kms_alias == "alias/orders-test-exports-config"
    error_message = "Parameter Store path or KMS alias convention not applied."
  }
  assert {
    condition     = output.environment.capabilities.config.parameters.BATCH_SIZE == "500" && output.environment.capabilities.config.publish_outputs
    error_message = "Parameters must be strings and publish_outputs defaults to true."
  }
}

run "secret_in_parameters_is_rejected" {
  command = plan
  variables {
    spec = {
      apiVersion = "aidlc.platform/v1"
      kind       = "Environment"
      metadata = {
        name        = "orders", tier = "test", application = "orders", owner = "team-orders",
        cost_centre = "CC-1001", data_classification = "internal", expiry_date = "2027-06-30",
        request     = { ticket = "ENV-30" }
      }
      region       = "us-east-1"
      capabilities = { config = { parameters = { API_KEY = "abc" } } }
    }
  }
  expect_failures = [var.spec]
}
