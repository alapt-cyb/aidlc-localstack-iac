# Environment root - GENERIC. Do not edit in an environment folder: CI checks that every blueprint
# root's main.tf, outputs.tf and versions.tf equal templates/environment/. What the environment
# needs is in environment.yaml next to this file; how it is built is in modules/.

module "spec" {
  source = "../../../../modules/spec"
  spec   = yamldecode(file("${path.module}/environment.yaml"))
}

module "environment" {
  source      = "../../../../modules/environment"
  environment = module.spec.environment
}
