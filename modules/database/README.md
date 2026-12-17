# modules/database - PLACEHOLDER (not implemented)

Reserved for `capabilities.database`. RDS is not in the LocalStack freemium licence, so the first
implementation is expected to target DynamoDB (`engine: dynamodb`) for the POC and RDS for real AWS.

Non-negotiable defaults when implemented: encryption at rest (KMS), `publicly_accessible = false`,
deletion protection and backups for `prod`, multi-AZ for `prod` (terraform-standards section 2).
Policy DEL-01 already treats `aws_dynamodb_table`, `aws_db_instance` and `aws_rds_cluster` as stateful.
