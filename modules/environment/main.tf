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

# Future capabilities (modules are placeholders today; modules/spec rejects them in a spec):
#   module "network"  { source = "../network"  count = ... }
#   module "compute"  { source = "../compute"  for_each = ... }
#   module "database" { source = "../database" for_each = ... }
#   module "iam"      { source = "../iam"      ... }
