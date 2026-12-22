variable "spec" {
  description = "Decoded environment.yaml (see schemas/environment.schema.json). CI validates the full schema; these rules are the plan-time safety net."
  type        = any

  validation {
    condition     = try(var.spec.apiVersion == "aidlc.platform/v1" && var.spec.kind == "Environment", false)
    error_message = "environment.yaml must start with apiVersion: aidlc.platform/v1 and kind: Environment."
  }

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}[a-z0-9]$", var.spec.metadata.name)) && can(regex("^[a-z][a-z0-9-]{1,20}[a-z0-9]$", var.spec.metadata.application))
    error_message = "metadata.name and metadata.application must be lower-case, 3-22 characters, letters, digits and hyphens."
  }

  validation {
    condition     = try(contains(["sandbox", "dev", "test", "uat", "staging", "prod", "shared"], var.spec.metadata.tier), false)
    error_message = "metadata.tier must be one of sandbox, dev, test, uat, staging, prod, shared."
  }

  validation {
    condition     = try(length(var.spec.metadata.owner) > 1 && length(var.spec.metadata.cost_centre) > 1, false)
    error_message = "metadata.owner and metadata.cost_centre are mandatory (tagging standard)."
  }

  validation {
    condition     = try(contains(["none", "public", "internal", "confidential", "restricted"], var.spec.metadata.data_classification), false)
    error_message = "metadata.data_classification must be one of none, public, internal, confidential, restricted."
  }

  validation {
    condition     = can(regex("^[a-z]{2}(-gov)?-[a-z]+-[0-9]$", var.spec.region))
    error_message = "region must be an AWS region name, for example us-east-1 or ap-south-1."
  }

  validation {
    condition = (
      contains(["prod", "shared"], try(var.spec.metadata.tier, "")) ||
      can(formatdate("YYYY", "${var.spec.metadata.expiry_date}T00:00:00Z"))
    )
    error_message = "metadata.expiry_date (YYYY-MM-DD) is required for every tier except prod and shared."
  }

  validation {
    condition = (
      try(var.spec.metadata.tier, "") == "shared" ||
      can(regex("^[A-Z][A-Z0-9]+-[0-9]+$", var.spec.metadata.request.ticket))
    )
    error_message = "metadata.request.ticket (Jira key, for example ENV-30) is required for every tier except shared."
  }

  validation {
    condition     = alltrue([for k in keys(try(var.spec.capabilities, {})) : contains(["storage", "config"], k)])
    error_message = "Only the 'storage' and 'config' capabilities are implemented. network, compute, database and iam are reserved: their modules are placeholders (modules/<name>/README.md)."
  }

  validation {
    condition = alltrue([
      for k in keys(try(var.spec.capabilities.config.parameters, {})) :
      !can(regex("(?i)(password|passwd|secret|token|api[_-]?key|private[_-]?key|credential)", k))
    ])
    error_message = "config.parameters holds non-secret values only. Declare secrets under config.secrets (a Secrets Manager container); their values never go into Git or Terraform."
  }

  validation {
    condition = (
      try(var.spec.metadata.composition, "blueprint") == "blueprint" ||
      length(keys(try(var.spec.capabilities, {}))) == 0
    )
    error_message = "A custom composition declares its resources in its own .tf files: capabilities must be empty."
  }

  validation {
    condition = (
      !contains(["prod", "shared"], try(var.spec.metadata.tier, "")) ||
      alltrue([for s in try(var.spec.capabilities.storage, []) : !try(s.force_destroy, false)])
    )
    error_message = "force_destroy is not allowed on prod or shared storage."
  }
}
