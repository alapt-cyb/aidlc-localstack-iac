# The only input of an environment root: where it is deployed. Supplied by CI from
# targets/<target>/target.tfvars - never by an agent and never per environment.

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
