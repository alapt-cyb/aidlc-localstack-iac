# CI identity: GitHub OIDC, no stored keys. One role per job purpose; the trust policy pins the
# repository and, for anything that writes, the GitHub environment (= the human gate), so only a
# job that passed its approval can assume it.
#
#   plan       PR and main plans: read everything, lock state, write saved plans. Cannot read secrets.
#   apply      gated apply job: create / change resources. Cannot read secrets or touch CI roles.
#   evidence   gated apply job, last step: append deployment records. Nothing else.
#   bootstrap  Platform break-glass: this stack (state bucket, keys, CI roles).

locals {
  oidc_host     = "token.actions.githubusercontent.com"
  oidc_arn      = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : "arn:${data.aws_partition.this.partition}:iam::${data.aws_caller_identity.this.account_id}:oidc-provider/${local.oidc_host}"
  repo          = var.github.repository
  apply_subject = [for e in var.github.apply_environments : "repo:${local.repo}:environment:${e}"]
  managed       = "arn:${data.aws_partition.this.partition}:iam::aws:policy"
  ci_role_arns  = "arn:${data.aws_partition.this.partition}:iam::${data.aws_caller_identity.this.account_id}:role/${var.name_prefix}-ci-*"

  # Values never reach CI: no secret reads, and no decrypt with any key except the state key.
  deny_secret_reads = {
    Sid      = "NoSecretValues"
    Effect   = "Deny"
    Action   = ["secretsmanager:GetSecretValue", "ssm:GetParameterHistory"]
    Resource = "*"
  }
  deny_foreign_decrypt = {
    Sid         = "NoDecryptOutsideState"
    Effect      = "Deny"
    Action      = ["kms:Decrypt", "kms:ReEncryptFrom"]
    NotResource = [aws_kms_key.tfstate.arn]
  }
}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_oidc_provider ? 1 : 0
  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "trust" {
  for_each = {
    plan      = ["repo:${local.repo}:pull_request", "repo:${local.repo}:ref:refs/heads/main"]
    apply     = local.apply_subject
    evidence  = local.apply_subject
    bootstrap = ["repo:${local.repo}:environment:${var.github.bootstrap_environment}"]
  }

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = each.value
    }
  }
}

resource "aws_iam_role" "plan" {
  name                 = "${var.name_prefix}-ci-plan"
  description          = "Terraform plan from pull requests and main (read-only, state lock, saved plans)"
  assume_role_policy   = data.aws_iam_policy_document.trust["plan"].json
  max_session_duration = 3600
}

resource "aws_iam_role" "apply" {
  name                 = "${var.name_prefix}-ci-apply"
  description          = "Terraform apply of an approved saved plan (gated GitHub environment only)"
  assume_role_policy   = data.aws_iam_policy_document.trust["apply"].json
  max_session_duration = 3600
}

resource "aws_iam_role" "evidence" {
  name                 = "${var.name_prefix}-ci-evidence"
  description          = "Append deployment evidence records (write once)"
  assume_role_policy   = data.aws_iam_policy_document.trust["evidence"].json
  max_session_duration = 3600
}

resource "aws_iam_role" "bootstrap" {
  name                 = "${var.name_prefix}-ci-bootstrap"
  description          = "Platform break-glass: account foundation (state, keys, CI roles)"
  assume_role_policy   = data.aws_iam_policy_document.trust["bootstrap"].json
  max_session_duration = 3600
}

# --- plan ----------------------------------------------------------------------------------------

resource "aws_iam_role_policy_attachment" "plan_read" {
  role       = aws_iam_role.plan.name
  policy_arn = "${local.managed}/ReadOnlyAccess"
}

resource "aws_iam_role_policy" "plan" {
  name = "terraform-plan"
  role = aws_iam_role.plan.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "ListState", Effect = "Allow", Action = "s3:ListBucket", Resource = aws_s3_bucket.state.arn },
      { Sid = "ReadState", Effect = "Allow", Action = "s3:GetObject", Resource = "${aws_s3_bucket.state.arn}/*" },
      { Sid = "LockState", Effect = "Allow", Action = ["s3:PutObject", "s3:DeleteObject"], Resource = "${aws_s3_bucket.state.arn}/*.tflock" },
      { Sid = "SavePlans", Effect = "Allow", Action = "s3:PutObject", Resource = "${aws_s3_bucket.plan.arn}/plans/*" },
      { Sid = "FindPlanBucket", Effect = "Allow", Action = "s3:ListBucket", Resource = aws_s3_bucket.plan.arn },
      { Sid = "StateKey", Effect = "Allow", Action = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*"], Resource = aws_kms_key.tfstate.arn },
      local.deny_secret_reads,
      local.deny_foreign_decrypt,
      { Sid = "NoStateWrites", Effect = "Deny", Action = "s3:PutObject", Resource = "${aws_s3_bucket.state.arn}/*.tfstate" },
    ]
  })
}

# --- apply ---------------------------------------------------------------------------------------

resource "aws_iam_role_policy_attachment" "apply_power_user" {
  role       = aws_iam_role.apply.name
  policy_arn = "${local.managed}/PowerUserAccess"
}

resource "aws_iam_role_policy" "apply" {
  name = "terraform-apply"
  role = aws_iam_role.apply.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "ListState", Effect = "Allow", Action = "s3:ListBucket", Resource = aws_s3_bucket.state.arn },
      { Sid = "WriteState", Effect = "Allow", Action = ["s3:GetObject", "s3:PutObject"], Resource = "${aws_s3_bucket.state.arn}/*" },
      { Sid = "LockState", Effect = "Allow", Action = "s3:DeleteObject", Resource = "${aws_s3_bucket.state.arn}/*.tflock" },
      { Sid = "ReadPlans", Effect = "Allow", Action = "s3:GetObject", Resource = "${aws_s3_bucket.plan.arn}/plans/*" },
      { Sid = "StateKey", Effect = "Allow", Action = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*"], Resource = aws_kms_key.tfstate.arn },
      {
        # Workload IAM (execution roles, their policies). PowerUserAccess has no IAM.
        Sid    = "WorkloadIam"
        Effect = "Allow"
        Action = [
          "iam:CreateRole", "iam:DeleteRole", "iam:UpdateRole", "iam:UpdateAssumeRolePolicy", "iam:TagRole", "iam:UntagRole",
          "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:AttachRolePolicy", "iam:DetachRolePolicy",
          "iam:CreatePolicy", "iam:DeletePolicy", "iam:CreatePolicyVersion", "iam:DeletePolicyVersion", "iam:TagPolicy",
          "iam:PassRole", "iam:CreateServiceLinkedRole",
        ]
        Resource = "*"
      },
      {
        Sid      = "NoChangesToCiIdentity"
        Effect   = "Deny"
        Action   = ["iam:*"]
        Resource = [local.ci_role_arns, local.oidc_arn]
      },
      local.deny_secret_reads,
      local.deny_foreign_decrypt,
    ]
  })
}

# --- evidence ------------------------------------------------------------------------------------

resource "aws_iam_role_policy" "evidence" {
  name = "append-evidence"
  role = aws_iam_role.evidence.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "FindBucket", Effect = "Allow", Action = "s3:ListBucket", Resource = aws_s3_bucket.evidence.arn },
      { Sid = "AppendRecords", Effect = "Allow", Action = "s3:PutObject", Resource = "${aws_s3_bucket.evidence.arn}/deployments/*" },
      { Sid = "EvidenceKey", Effect = "Allow", Action = ["kms:GenerateDataKey*", "kms:Encrypt"], Resource = aws_kms_key.evidence.arn },
    ]
  })
}

# --- bootstrap (break-glass) ---------------------------------------------------------------------

resource "aws_iam_role_policy_attachment" "bootstrap_admin" {
  role       = aws_iam_role.bootstrap.name
  policy_arn = "${local.managed}/AdministratorAccess"
}
