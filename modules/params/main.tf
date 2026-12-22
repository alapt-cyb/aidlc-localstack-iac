# modules/params - runtime configuration and secret containers for one environment.
#
#   parameters  -> SSM Parameter Store, type String, <path_prefix>/<key>       (values in Git: non-secret)
#   secrets     -> Secrets Manager, <path_prefix>/<name>, encrypted with the environment's own KMS key
#                  container ONLY: no aws_secretsmanager_secret_version here, ever (policy SEC-01)
#
# The application reads both at start-up with its own runtime role (read_policy_json): ECS task
# definition `secrets: valueFrom`, the Lambda extension / SDK at init, External Secrets on EKS.
# CI roles cannot read secret values (modules/foundation denies GetSecretValue and foreign decrypt).

data "aws_caller_identity" "this" {}
data "aws_partition" "this" {}
data "aws_region" "this" {}

locals {
  has_secrets  = length(var.secrets) > 0
  account_root = "arn:${data.aws_partition.this.partition}:iam::${data.aws_caller_identity.this.account_id}:root"
  param_arn    = "arn:${data.aws_partition.this.partition}:ssm:${data.aws_region.this.region}:${data.aws_caller_identity.this.account_id}:parameter${var.path_prefix}"
  secrets      = { for s in var.secrets : s.name => s }
}

resource "aws_kms_key" "this" {
  count                   = local.has_secrets ? 1 : 0
  description             = "Secrets of ${var.path_prefix}"
  enable_key_rotation     = true
  deletion_window_in_days = 30

  # Root statement = the account decides through IAM (the runtime role's read_policy_json). The CI
  # roles are explicitly denied decrypt with this key by modules/foundation.
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [{
        Sid       = "AccountAdministrationAndIam"
        Effect    = "Allow"
        Principal = { AWS = local.account_root }
        Action    = "kms:*"
        Resource  = "*"
      }],
      length(var.reader_role_arns) == 0 ? [] : [{
        Sid       = "ApplicationRuntimeDecrypt"
        Effect    = "Allow"
        Principal = { AWS = var.reader_role_arns }
        Action    = ["kms:Decrypt", "kms:DescribeKey"]
        Resource  = "*"
        Condition = { StringEquals = { "kms:ViaService" = "secretsmanager.${data.aws_region.this.region}.amazonaws.com" } }
      }],
    )
  })

  tags = var.tags
}

resource "aws_kms_alias" "this" {
  count         = local.has_secrets ? 1 : 0
  name          = var.kms_alias
  target_key_id = aws_kms_key.this[0].key_id
}

resource "aws_ssm_parameter" "this" {
  for_each = var.parameters

  name        = "${var.path_prefix}/${each.key}"
  type        = "String"
  tier        = "Standard"
  data_type   = "text"
  value       = each.value
  description = "Runtime configuration (non-secret), managed by Terraform"
  tags        = var.tags
}

resource "aws_secretsmanager_secret" "this" {
  for_each = local.secrets

  name                    = "${var.path_prefix}/${each.key}"
  description             = each.value.description != "" ? each.value.description : "Value set by the owner or by rotation, never by Terraform"
  kms_key_id              = aws_kms_key.this[0].arn
  recovery_window_in_days = var.recovery_window_days
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_policy" "this" {
  for_each = length(var.reader_role_arns) == 0 ? {} : local.secrets

  secret_arn = aws_secretsmanager_secret.this[each.key].arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "ApplicationRuntimeRead"
      Effect    = "Allow"
      Principal = { AWS = var.reader_role_arns }
      Action    = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
      Resource  = "*"
    }]
  })
}
