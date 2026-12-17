variable "environment" {
  description = "Normalised spec from modules/spec (output.environment)."
  type = object({
    name   = string
    tier   = string
    region = string
    ticket = string
    tags   = map(string)
    capabilities = object({
      storage = list(object({
        name          = string
        bucket_name   = string
        versioning    = bool
        force_destroy = bool
        kms_key_arn   = string
      }))
    })
  })
}
