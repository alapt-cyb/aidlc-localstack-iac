# Standard outputs every environment root exposes (evidence + verification contract). The service
# outputs (service_url, ...) are in inventory-service.tf.

output "environment" {
  description = "Identity and traceability of this environment (evidence)."
  value = {
    name   = module.spec.environment.name
    tier   = module.spec.environment.tier
    region = module.spec.environment.region
    ticket = module.spec.environment.ticket
    target = var.target.name
  }
}

output "verification" {
  description = "Post-apply verification contract (aidlc.verification/v1). Empty in bootstrap mode."
  value = {
    schema      = "aidlc.verification/v1"
    environment = module.spec.environment.name
    tier        = module.spec.environment.tier
    ticket      = module.spec.environment.ticket
    region      = module.spec.environment.region
    checks = [
      for a in aws_lambda_alias.inventory_service_live : {
        type   = "lambda_alias"
        id     = "${a.function_name}:${a.name}"
        expect = { exists = true, function_name = a.function_name, alias = a.name }
      }
    ]
  }
}
