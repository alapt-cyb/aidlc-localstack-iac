output "environment" {
  description = "Normalised environment specification: identity, placement, tags and capabilities with defaults applied."
  value = {
    name                = local.m.name
    tier                = local.tier
    application         = local.m.application
    owner               = local.m.owner
    data_classification = local.m.data_classification
    composition         = try(local.m.composition, "blueprint")
    region              = var.spec.region
    region_short        = local.region_short
    prefix              = local.prefix
    ticket              = local.ticket
    request_url         = try(local.m.request.url, null)
    iaca_session        = try(local.m.request.iaca_session, null)
    expiry_date         = try(local.m.expiry_date, null)
    tags                = local.tags
    capabilities = {
      storage = local.storage
      config  = local.config
    }
  }
}
