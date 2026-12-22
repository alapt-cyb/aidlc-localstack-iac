# Customer-managed keys, one per data class. The key policy is a second, independent permission
# layer: an IAM grant on the bucket alone does not let anyone read state or evidence.
#   tfstate   state bucket + plan bucket   use: plan, apply, bootstrap roles
#   evidence  evidence store               encrypt: evidence role; decrypt: evidence readers
# Application secrets get their own keys from modules/params; CI roles cannot decrypt those.

locals {
  account_root = "arn:${data.aws_partition.this.partition}:iam::${data.aws_caller_identity.this.account_id}:root"

  # Key administration stays with the account (break-glass, key policy changes); it does NOT
  # include using the key to decrypt.
  key_admin_actions = [
    "kms:Create*", "kms:Describe*", "kms:Enable*", "kms:List*", "kms:Put*", "kms:Update*",
    "kms:Revoke*", "kms:Disable*", "kms:Get*", "kms:Delete*", "kms:TagResource", "kms:UntagResource",
    "kms:ScheduleKeyDeletion", "kms:CancelKeyDeletion",
  ]
}

resource "aws_kms_key" "tfstate" {
  description             = "${var.name_prefix}: Terraform state and saved plans"
  enable_key_rotation     = true
  deletion_window_in_days = var.kms_deletion_window_days

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "KeyAdministration"
        Effect    = "Allow"
        Principal = { AWS = local.account_root }
        Action    = local.key_admin_actions
        Resource  = "*"
      },
      {
        Sid       = "UseByTerraformCi"
        Effect    = "Allow"
        Principal = { AWS = [aws_iam_role.plan.arn, aws_iam_role.apply.arn, aws_iam_role.bootstrap.arn] }
        Action    = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:DescribeKey"]
        Resource  = "*"
      },
    ]
  })

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_kms_alias" "tfstate" {
  name          = "alias/${var.name_prefix}-tfstate"
  target_key_id = aws_kms_key.tfstate.key_id
}

resource "aws_kms_key" "evidence" {
  description             = "${var.name_prefix}: deployment evidence store"
  enable_key_rotation     = true
  deletion_window_in_days = var.kms_deletion_window_days

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid       = "KeyAdministration"
          Effect    = "Allow"
          Principal = { AWS = local.account_root }
          Action    = local.key_admin_actions
          Resource  = "*"
        },
        {
          Sid       = "WriteEvidence"
          Effect    = "Allow"
          Principal = { AWS = [aws_iam_role.evidence.arn] }
          Action    = ["kms:GenerateDataKey*", "kms:Encrypt", "kms:DescribeKey"]
          Resource  = "*"
        },
      ],
      length(var.evidence_reader_arns) == 0 ? [] : [{
        Sid       = "ReadEvidence"
        Effect    = "Allow"
        Principal = { AWS = var.evidence_reader_arns }
        Action    = ["kms:Decrypt", "kms:DescribeKey"]
        Resource  = "*"
      }],
    )
  })

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_kms_alias" "evidence" {
  name          = "alias/${var.name_prefix}-evidence"
  target_key_id = aws_kms_key.evidence.key_id
}
