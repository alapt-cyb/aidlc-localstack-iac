# Custom environment root: the spec drives region and mandatory tags (providers.tf); the
# resources are declared in inventory-service.tf.

module "spec" {
  source = "../../../../modules/spec"
  spec   = yamldecode(file("${path.module}/environment.yaml"))
}
