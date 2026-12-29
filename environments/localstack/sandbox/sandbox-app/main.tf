# Custom environment root. The spec provides region and mandatory tags.

module "spec" {
  source = "../../../../modules/spec"
  spec   = yamldecode(file("${path.module}/environment.yaml"))
}
