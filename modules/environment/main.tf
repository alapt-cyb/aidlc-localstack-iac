# modules/environment - the blueprint: maps a normalised spec's capabilities to building-block
# modules. This is the only place that decides HOW a capability is implemented. Adding a
# capability = a new building-block module + one block here + the schema entry; existing
# environments and their specs do not change.

module "storage" {
  source   = "../storage"
  for_each = { for s in var.environment.capabilities.storage : s.name => s }

  bucket_name   = each.value.bucket_name
  versioning    = each.value.versioning
  force_destroy = each.value.force_destroy
  kms_key_arn   = each.value.kms_key_arn
  tags          = { Component = each.key }
}

# Runtime configuration: the spec's parameters, plus (publish_outputs) what the other building
# blocks produced, so the application reads names from Parameter Store instead of hard-coding them.
locals {
  config = var.environment.capabilities.config
  published = local.config == null ? {} : (!local.config.publish_outputs ? {} : {
    for k, m in module.storage : "storage/${k}/bucket" => m.bucket
  })
}

module "params" {
  source = "../params"
  count  = local.config == null ? 0 : 1

  path_prefix = local.config.path_prefix
  kms_alias   = local.config.kms_alias
  parameters  = merge(local.config.parameters, local.published)
  secrets     = local.config.secrets
  tags        = { Component = "config" }
}

# Future capabilities (modules are placeholders today; modules/spec rejects them in a spec):
#   module "network"  { source = "../network"  count = ... }
#   module "compute"  { source = "../compute"  for_each = ... }
#   module "database" { source = "../database" for_each = ... }
#   module "iam"      { source = "../iam"      ... }
