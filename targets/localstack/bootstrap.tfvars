# Account foundation settings for the LocalStack target (bootstrap/, passed by scripts/ci/bootstrap.sh).
# Bucket names come from ci.env. Production targets: COMPLIANCE retention and 30-day key deletion.
region = "us-east-1"

tags = {
  Application        = "aidlc"
  Environment        = "shared"
  Stack              = "bootstrap"
  Owner              = "platform"
  CostCentre         = "platform"
  DataClassification = "internal"
  ManagedBy          = "terraform"
  Ticket             = "none"
}

github = {
  repository            = "alapt-cyb/aidlc-localstack-iac"
  apply_environments    = ["localstack"]
  bootstrap_environment = "localstack"
}

# Emulator: short windows, so a LocalStack lab does not accumulate locked objects.
evidence_retention       = { mode = "GOVERNANCE", days = 30 }
kms_deletion_window_days = 7
