variable "environment" {
  description = "Normalised spec from modules/spec (output.environment)."
  type = object({
    name        = string
    tier        = string
    application = string
    region      = string
    ticket      = string
    tags        = map(string)
    capabilities = object({
      storage = list(object({
        name          = string
        bucket_name   = string
        versioning    = bool
        force_destroy = bool
        kms_key_arn   = string
      }))
      config = optional(object({
        path_prefix     = string
        kms_alias       = string
        parameters      = map(string)
        secrets         = list(object({ name = string, description = string }))
        publish_outputs = bool
      }))
    })
  })
}
