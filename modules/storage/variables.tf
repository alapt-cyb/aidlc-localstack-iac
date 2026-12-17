variable "bucket_name" {
  description = "Exact bucket name (the caller applies the naming convention)."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.bucket_name))
    error_message = "bucket_name must be a valid S3 bucket name (3-63 lower-case characters)."
  }
}

variable "versioning" {
  description = "Enable object versioning."
  type        = bool
  default     = true
}

variable "force_destroy" {
  description = "Allow Terraform to delete the bucket while it still holds objects."
  type        = bool
  default     = false
}

variable "kms_key_arn" {
  description = "Customer-managed KMS key for SSE-KMS. null = SSE-S3 (AES256)."
  type        = string
  default     = null
}

variable "tags" {
  description = "Resource tags in addition to the provider default_tags."
  type        = map(string)
  default     = {}
}
