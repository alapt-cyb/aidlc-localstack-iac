output "path_prefix" {
  description = "Hierarchy the application reads (GetParametersByPath)."
  value       = var.path_prefix
}

output "parameters" {
  description = "Parameter key => full SSM name."
  value       = { for k, p in aws_ssm_parameter.this : k => p.name }
}

output "secrets" {
  description = "Secret name => ARN (for an ECS secrets valueFrom, a Lambda env var holding the id, ...)."
  value       = { for k, s in aws_secretsmanager_secret.this : k => s.arn }
}

output "kms_key_arn" {
  description = "Key encrypting the secrets (null without secrets)."
  value       = one(aws_kms_key.this[*].arn)
}

output "read_policy_json" {
  description = "IAM policy for the application's runtime role: read its own parameters and secrets, decrypt through Secrets Manager only."
  value = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [{
        Sid      = "ReadOwnParameters"
        Effect   = "Allow"
        Action   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
        Resource = [local.param_arn, "${local.param_arn}/*"]
      }],
      [for k in aws_kms_key.this : {
        Sid      = "ReadOwnSecrets"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
        Resource = [for s in aws_secretsmanager_secret.this : s.arn]
      }],
      [for k in aws_kms_key.this : {
        Sid       = "DecryptOwnSecrets"
        Effect    = "Allow"
        Action    = "kms:Decrypt"
        Resource  = k.arn
        Condition = { StringEquals = { "kms:ViaService" = "secretsmanager.${data.aws_region.this.region}.amazonaws.com" } }
      }],
    )
  })
}

output "verification" {
  description = "Checks for scripts/ci/verify_environment.py. Secrets are checked for existence and key, never for their value."
  value = concat(
    [for k, p in aws_ssm_parameter.this : {
      type   = "ssm_parameter"
      id     = "${var.path_prefix}/${k}"
      expect = { exists = true, type = "String" }
    }],
    [for k, s in local.secrets : {
      type   = "secretsmanager_secret"
      id     = "${var.path_prefix}/${k}"
      expect = { exists = true, kms_key_alias = var.kms_alias }
    }],
    local.has_secrets ? [{
      type   = "kms_key"
      id     = var.kms_alias
      expect = { exists = true, rotation = true }
    }] : [],
  )
}
