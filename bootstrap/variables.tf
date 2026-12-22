variable "target" {
  description = "Deployment target settings (targets/<target>/target.tfvars)."
  type = object({
    name              = string
    emulator          = bool
    endpoint_url      = optional(string)
    s3_use_path_style = optional(bool, false)
  })

  validation {
    condition     = !var.target.emulator || var.target.endpoint_url != null
    error_message = "An emulator target needs endpoint_url, otherwise calls would go to real AWS."
  }
}

variable "region" {
  description = "Region of the foundation (the state bucket's region in backend.hcl)."
  type        = string
}

variable "tags" {
  description = "Mandatory tags (TAG-01) for every foundation resource."
  type        = map(string)
}

variable "state_bucket" {
  type = string
}

variable "plan_bucket" {
  type = string
}

variable "evidence_bucket" {
  type = string
}

variable "name_prefix" {
  type    = string
  default = "aidlc"
}

variable "github" {
  type = object({
    repository            = string
    apply_environments    = list(string)
    bootstrap_environment = string
  })
}

variable "create_oidc_provider" {
  type    = bool
  default = true
}

variable "evidence_retention" {
  type = object({
    mode = string
    days = number
  })
  default = { mode = "GOVERNANCE", days = 365 }
}

variable "evidence_reader_arns" {
  type    = list(string)
  default = []
}

variable "state_noncurrent_days" {
  type    = number
  default = 90
}

variable "plan_retention_days" {
  type    = number
  default = 7
}

variable "kms_deletion_window_days" {
  type    = number
  default = 30
}
