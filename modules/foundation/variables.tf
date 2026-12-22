variable "state_bucket" {
  description = "Terraform state bucket (every root's state: <root path>/terraform.tfstate; bootstrap's own: bootstrap/terraform.tfstate)."
  type        = string
}

variable "plan_bucket" {
  description = "Saved plan files passed from the deploy plan job to the gated apply job (plans/<root>/run-<id>/tfplan)."
  type        = string
}

variable "evidence_bucket" {
  description = "Write-once deployment evidence store (deployments/<root>/...)."
  type        = string
}

variable "name_prefix" {
  description = "Prefix of KMS aliases and IAM role names."
  type        = string
  default     = "aidlc"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name_prefix))
    error_message = "name_prefix must be lower-case letters, digits and hyphens."
  }
}

variable "github" {
  description = "Repository whose workflows may assume the CI roles, and the GitHub environments (required reviewers) that gate apply and bootstrap."
  type = object({
    repository            = string
    apply_environments    = list(string)
    bootstrap_environment = string
  })

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github.repository)) && length(var.github.apply_environments) > 0
    error_message = "github.repository must be owner/name and apply_environments must not be empty."
  }
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC identity provider. false when the account already has one (one per account)."
  type        = bool
  default     = true
}

variable "evidence_retention" {
  description = "Object Lock default retention on the evidence store. GOVERNANCE can be lifted by the break-glass role; COMPLIANCE cannot be lifted by anyone (production)."
  type = object({
    mode = string
    days = number
  })
  default = { mode = "GOVERNANCE", days = 365 }

  validation {
    condition     = contains(["GOVERNANCE", "COMPLIANCE"], var.evidence_retention.mode) && var.evidence_retention.days >= 1
    error_message = "evidence_retention.mode must be GOVERNANCE or COMPLIANCE, days >= 1."
  }
}

variable "evidence_reader_arns" {
  description = "Principals that may read evidence (auditors, the DEPLOYA/RELA read-only role)."
  type        = list(string)
  default     = []
}

variable "state_noncurrent_days" {
  description = "How long previous state versions are kept (first recovery path)."
  type        = number
  default     = 90
}

variable "plan_retention_days" {
  description = "Saved plans can hold sensitive values: they expire after this many days."
  type        = number
  default     = 7
}

variable "kms_deletion_window_days" {
  description = "Waiting period before a scheduled KMS key deletion takes effect."
  type        = number
  default     = 30

  validation {
    condition     = var.kms_deletion_window_days >= 7 && var.kms_deletion_window_days <= 30
    error_message = "kms_deletion_window_days must be 7-30."
  }
}
