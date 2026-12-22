# modules/spec - the environment specification contract.
#
# Turns environment.yaml (WHAT) into one normalised object every root and module consumes: naming,
# mandatory tags, defaults. It creates no resources and uses no provider, so a root's provider
# block may read its outputs (region, default tags) without a dependency cycle.

locals {
  m    = var.spec.metadata
  tier = local.m.tier

  # <app>-<env>-<component>-<region-short> (references/terraform-standards.md section 3)
  region_short_map = {
    "us-east-1"      = "use1"
    "us-east-2"      = "use2"
    "us-west-1"      = "usw1"
    "us-west-2"      = "usw2"
    "eu-west-1"      = "euw1"
    "eu-west-2"      = "euw2"
    "eu-central-1"   = "euc1"
    "ap-south-1"     = "aps1"
    "ap-south-2"     = "aps2"
    "ap-southeast-1" = "apse1"
    "ap-southeast-2" = "apse2"
    "ap-northeast-1" = "apne1"
  }
  region_short = lookup(local.region_short_map, var.spec.region, replace(var.spec.region, "-", ""))
  prefix       = "${local.m.application}-${local.tier}"

  ticket = try(local.m.request.ticket, "none")

  # Mandatory tags, applied through the provider's default_tags in every root.
  tags = merge(
    {
      Application        = local.m.application
      Environment        = local.tier
      Stack              = local.m.name
      Owner              = local.m.owner
      CostCentre         = local.m.cost_centre
      DataClassification = local.m.data_classification
      ManagedBy          = "terraform"
      Ticket             = local.ticket
    },
    try(local.m.expiry_date, null) == null ? {} : { ExpiryDate = local.m.expiry_date },
  )

  storage = [
    for s in try(var.spec.capabilities.storage, []) : {
      name          = s.name
      bucket_name   = try(s.name_override, null) != null ? s.name_override : "${local.prefix}-${s.name}-${local.region_short}"
      versioning    = try(s.versioning, true)
      force_destroy = try(s.force_destroy, false)
      kms_key_arn   = try(s.kms_key_arn, null)
    }
  ]

  # Runtime configuration (modules/params). Parameter store path: /<application>/<tier>, plus
  # /<name> when the environment name differs from the application.
  config_spec = try(var.spec.capabilities.config, null)
  config = local.config_spec == null ? null : {
    path_prefix     = "/${local.m.application}/${local.tier}${local.m.name == local.m.application ? "" : "/${local.m.name}"}"
    kms_alias       = "alias/${local.prefix}${local.m.name == local.m.application ? "" : "-${local.m.name}"}-config"
    parameters      = { for k, v in try(local.config_spec.parameters, {}) : k => tostring(v) }
    secrets         = [for s in try(local.config_spec.secrets, []) : { name = s.name, description = try(s.description, "") }]
    publish_outputs = try(local.config_spec.publish_outputs, true)
  }
}
