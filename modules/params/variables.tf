variable "path_prefix" {
  description = "Hierarchy every name lives under: /<application>/<tier>[/<environment>]."
  type        = string

  validation {
    condition     = can(regex("^(/[a-z][a-z0-9-]{1,30}){2,3}$", var.path_prefix))
    error_message = "path_prefix must look like /<application>/<tier> or /<application>/<tier>/<name>."
  }
}

variable "parameters" {
  description = "Non-secret runtime values -> SSM String parameters <path_prefix>/<key>. Keys may contain '/' for grouping (storage/exports/bucket)."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for k in keys(var.parameters) : can(regex("^[A-Za-z][A-Za-z0-9_.-]{0,62}(/[A-Za-z0-9_.-]{1,63}){0,3}$", k))])
    error_message = "Parameter keys: letters, digits, _ . - and up to three '/' groups."
  }

  validation {
    condition     = alltrue([for k in keys(var.parameters) : !can(regex("(?i)(password|passwd|secret|token|api[_-]?key|private[_-]?key|credential)", k))])
    error_message = "A parameter key looks like a secret. Declare it under secrets (a Secrets Manager container); secret values never go through Terraform."
  }
}

variable "secrets" {
  description = "Secrets Manager containers <path_prefix>/<name>. Terraform creates the container, its KMS key and its access policy only - never a value. The value comes from the owner (once, outside Git) or a rotation function."
  type = list(object({
    name        = string
    description = optional(string, "")
  }))
  default = []

  validation {
    condition     = alltrue([for s in var.secrets : can(regex("^[a-z][a-z0-9-]{1,40}$", s.name))])
    error_message = "Secret names: lower-case letters, digits and hyphens."
  }
}

variable "kms_alias" {
  description = "Alias of the environment's config key (created when there is at least one secret), for example alias/orders-test-config."
  type        = string

  validation {
    condition     = can(regex("^alias/[a-z][a-z0-9-]{1,60}$", var.kms_alias))
    error_message = "kms_alias must be alias/<name>."
  }
}

variable "reader_role_arns" {
  description = "Runtime roles of the application that may read these parameters and secrets (granted in the secret resource policy). Empty: grant through read_policy_json on the role instead."
  type        = list(string)
  default     = []
}

variable "recovery_window_days" {
  description = "Days a deleted secret can still be restored."
  type        = number
  default     = 30

  validation {
    condition     = var.recovery_window_days >= 7 && var.recovery_window_days <= 30
    error_message = "recovery_window_days must be 7-30."
  }
}

variable "tags" {
  description = "Tags in addition to the provider default_tags."
  type        = map(string)
  default     = {}
}
