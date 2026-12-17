# Organisation controls enforced on the Terraform plan JSON (terraform show -json tfplan).
# Control ids follow deploy-engineering/agents/deploy/iac-policy/references/policy-as-code.md, so
# IACA's predicted policy report, this enforced result and RELA's evidence use the same ids.
# The source of each control is listed in policies/standards.yaml (Confluence page placeholder).
#
#   deny  -> blocks the plan job (and therefore merge and deploy)
#   warn  -> reported to RELA as a risk input, does not block
#
# A deny can be waived only by an entry in policies/exceptions.yaml (control + exact resource
# address + expiry + approver). Agents may request an exception in a PR; they never edit rules.
package main

import rego.v1

mandatory_tags := {"Application", "Environment", "Owner", "CostCentre", "DataClassification", "ManagedBy", "Ticket"}

stateful_types := {
	"aws_s3_bucket", "aws_dynamodb_table", "aws_db_instance", "aws_rds_cluster",
	"aws_efs_file_system", "aws_ebs_volume", "aws_kms_key",
}

protected_tiers := {"prod", "shared"}

# ---------------------------------------------------------------- helpers

managed contains rc if {
	some rc in input.resource_changes
	rc.mode == "managed"
}

module_of(rc) := object.get(rc, "module_address", "")

is_delete_only(rc) if rc.change.actions == ["delete"]

writes(rc) if {
	some a in rc.change.actions
	a in {"create", "update"}
}

deletes(rc) if "delete" in rc.change.actions

excepted(control, address) if {
	some e in data.exceptions
	e.control == control
	e.address == address
	time.parse_ns("2006-01-02", e.expires) > time.now_ns()
}

# ---------------------------------------------------------------- S3-01 block public access

deny contains msg if {
	some rc in managed
	rc.type == "aws_s3_bucket"
	not is_delete_only(rc)
	not full_public_access_block(module_of(rc))
	not excepted("S3-01", rc.address)
	msg := sprintf("S3-01 block public access: %s has no aws_s3_bucket_public_access_block with all four settings true in the same module", [rc.address])
}

full_public_access_block(mod) if {
	some p in managed
	p.type == "aws_s3_bucket_public_access_block"
	module_of(p) == mod
	not is_delete_only(p)
	a := p.change.after
	a.block_public_acls == true
	a.block_public_policy == true
	a.ignore_public_acls == true
	a.restrict_public_buckets == true
}

# ---------------------------------------------------------------- ENC-01 encryption at rest

deny contains msg if {
	some rc in managed
	rc.type == "aws_s3_bucket"
	not is_delete_only(rc)
	not bucket_encrypted(module_of(rc))
	not excepted("ENC-01", rc.address)
	msg := sprintf("ENC-01 encryption at rest: %s has no server-side encryption configuration (AES256 or aws:kms) in the same module", [rc.address])
}

bucket_encrypted(mod) if {
	some e in managed
	e.type == "aws_s3_bucket_server_side_encryption_configuration"
	module_of(e) == mod
	not is_delete_only(e)
	some r in e.change.after.rule
	some d in r.apply_server_side_encryption_by_default
	d.sse_algorithm in {"AES256", "aws:kms", "aws:kms:dsse"}
}

# ---------------------------------------------------------------- TAG-01 mandatory tags

deny contains msg if {
	some rc in managed
	writes(rc)
	tags := rc.change.after.tags_all
	is_object(tags)
	missing := {t | some t in mandatory_tags; not tags[t]}
	count(missing) > 0
	not excepted("TAG-01", rc.address)
	msg := sprintf("TAG-01 mandatory tags: %s is missing %v", [rc.address, sort(missing)])
}

deny contains msg if {
	some rc in managed
	writes(rc)
	tags := rc.change.after.tags_all
	is_object(tags)
	not tags.Environment in protected_tiers
	not tags.ExpiryDate
	not excepted("TAG-01", rc.address)
	msg := sprintf("TAG-01 mandatory tags: %s is non-production (Environment=%v) and has no ExpiryDate", [rc.address, object.get(tags, "Environment", "?")])
}

# ---------------------------------------------------------------- DEL-01 stateful deletes

deny contains msg if {
	some rc in managed
	rc.type in stateful_types
	deletes(rc)
	object.get(rc.change.before, ["tags_all", "Environment"], "") in protected_tiers
	not excepted("DEL-01", rc.address)
	msg := sprintf("DEL-01 stateful resource on a protected tier would be %v: %s", [rc.change.actions, rc.address])
}

warn contains msg if {
	some rc in managed
	rc.type in stateful_types
	deletes(rc)
	not object.get(rc.change.before, ["tags_all", "Environment"], "") in protected_tiers
	msg := sprintf("DEL-01 stateful resource would be %v (non-protected tier, review data loss): %s", [rc.change.actions, rc.address])
}

# ---------------------------------------------------------------- EXP-01 unauthenticated exposure

deny contains msg if {
	some rc in managed
	rc.type == "aws_lambda_function_url"
	writes(rc)
	rc.change.after.authorization_type == "NONE"
	not excepted("EXP-01", rc.address)
	msg := sprintf("EXP-01 public exposure: %s has authorization_type NONE without an approved exception", [rc.address])
}

# ---------------------------------------------------------------- IAM-01 no wildcard admin

iam_policy_types := {"aws_iam_policy", "aws_iam_role_policy", "aws_iam_user_policy", "aws_iam_group_policy"}

deny contains msg if {
	some rc in managed
	rc.type in iam_policy_types
	writes(rc)
	is_string(rc.change.after.policy)
	doc := json.unmarshal(rc.change.after.policy)
	some s in as_array(doc.Statement)
	s.Effect == "Allow"
	"*" in as_array(s.Action)
	"*" in as_array(object.get(s, "Resource", []))
	not excepted("IAM-01", rc.address)
	msg := sprintf("IAM-01 wildcard admin: %s allows \"*\" on \"*\"", [rc.address])
}

as_array(x) := x if is_array(x)

as_array(x) := [x] if not is_array(x)

# ---------------------------------------------------------------- exception visibility (RELA input)

warn contains msg if {
	some e in data.exceptions
	some rc in managed
	rc.address == e.address
	time.parse_ns("2006-01-02", e.expires) > time.now_ns()
	msg := sprintf("EXCEPTION %s in use: %s waived on %s until %s (approved by %s)", [e.id, e.control, e.address, e.expires, e.approved_by])
}

warn contains msg if {
	some e in data.exceptions
	time.parse_ns("2006-01-02", e.expires) <= time.now_ns()
	msg := sprintf("EXCEPTION %s expired on %s: %s on %s is enforced again", [e.id, e.expires, e.control, e.address])
}
