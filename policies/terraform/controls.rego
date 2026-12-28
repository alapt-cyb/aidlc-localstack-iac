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

# ---------------------------------------------------------------- SEC-01 / SEC-02 no secret values in Terraform
# Terraform stores attribute values in state as plain text and `sensitive` only hides them from the
# console. Secret values therefore never pass through Terraform: Terraform creates the container
# (modules/params), the owner or a rotation function sets the value. Write-only arguments
# (secret_string_wo, value_wo) are allowed because they never reach the plan or the state.

deny contains msg if {
	some rc in managed
	rc.type == "aws_secretsmanager_secret_version"
	writes(rc)
	some attr in ["secret_string", "secret_binary"]
	object.get(rc.change.after, attr, null) != null
	not excepted("SEC-01", rc.address)
	msg := sprintf("SEC-01 secret value in Terraform: %s sets %s, which is stored in state. Create the container only (modules/params) or use the write-only argument", [rc.address, attr])
}

deny contains msg if {
	some rc in managed
	rc.type == "aws_ssm_parameter"
	writes(rc)
	rc.change.after.type == "SecureString"
	object.get(rc.change.after, "value", null) != null
	not excepted("SEC-02", rc.address)
	msg := sprintf("SEC-02 secret value in Terraform: %s is a SecureString with a value, which is stored in state. Use a Secrets Manager container or value_wo", [rc.address])
}

# ---------------------------------------------------------------- ENC-02 secrets under a customer-managed key

deny contains msg if {
	some rc in managed
	rc.type == "aws_secretsmanager_secret"
	writes(rc)
	not customer_key(rc.change)
	not excepted("ENC-02", rc.address)
	msg := sprintf("ENC-02 secret encryption: %s has no customer-managed kms_key_id (the AWS-managed key cannot be scoped to the application)", [rc.address])
}

customer_key(change) if {
	k := object.get(change.after, "kms_key_id", null)
	is_string(k)
	k != ""
	not startswith(k, "alias/aws/")
}

customer_key(change) if {
	# known only after apply: the key is created in the same plan (modules/params)
	object.get(object.get(change, "after_unknown", {}), "kms_key_id", false) == true
}

# ---------------------------------------------------------------- IAT-* sandbox network / compute controls
# Source: Sandbox Infrastructure Security Standard v4 (Confluence IAT, page 97288195).

open_cidrs := {"0.0.0.0/0", "::/0"}

list_or_empty(x) := x if is_array(x)

list_or_empty(x) := [] if not is_array(x)

# IAT-NET-01 no inbound rule from anywhere
deny contains msg if {
	some rc in managed
	rc.type == "aws_security_group"
	writes(rc)
	some r in list_or_empty(rc.change.after.ingress)
	some c in array.concat(list_or_empty(object.get(r, "cidr_blocks", [])), list_or_empty(object.get(r, "ipv6_cidr_blocks", [])))
	c in open_cidrs
	not excepted("IAT-NET-01", rc.address)
	msg := sprintf("IAT-NET-01 public ingress: %s allows inbound from %s", [rc.address, c])
}

deny contains msg if {
	some rc in managed
	rc.type == "aws_security_group_rule"
	writes(rc)
	rc.change.after.type == "ingress"
	some c in array.concat(list_or_empty(object.get(rc.change.after, "cidr_blocks", [])), list_or_empty(object.get(rc.change.after, "ipv6_cidr_blocks", [])))
	c in open_cidrs
	not excepted("IAT-NET-01", rc.address)
	msg := sprintf("IAT-NET-01 public ingress: %s allows inbound from %s", [rc.address, c])
}

deny contains msg if {
	some rc in managed
	rc.type == "aws_vpc_security_group_ingress_rule"
	writes(rc)
	some c in [object.get(rc.change.after, "cidr_ipv4", null), object.get(rc.change.after, "cidr_ipv6", null)]
	c in open_cidrs
	not excepted("IAT-NET-01", rc.address)
	msg := sprintf("IAT-NET-01 public ingress: %s allows inbound from %s", [rc.address, c])
}

# IAT-NET-02 private compute: no public IP on instances, no auto-assign on subnets
deny contains msg if {
	some rc in managed
	rc.type == "aws_instance"
	writes(rc)
	rc.change.after.associate_public_ip_address == true
	not excepted("IAT-NET-02", rc.address)
	msg := sprintf("IAT-NET-02 private compute: %s launches with a public IP", [rc.address])
}

deny contains msg if {
	some rc in managed
	rc.type == "aws_subnet"
	writes(rc)
	rc.change.after.map_public_ip_on_launch == true
	not excepted("IAT-NET-02", rc.address)
	msg := sprintf("IAT-NET-02 private compute: %s assigns public IPv4 addresses automatically", [rc.address])
}

# IAT-ENC-01 every EBS volume, including the EC2 root volume, is configured encrypted = true
deny contains msg if {
	some rc in managed
	rc.type == "aws_instance"
	writes(rc)
	not root_encrypted(rc.change.after)
	not excepted("IAT-ENC-01", rc.address)
	msg := sprintf("IAT-ENC-01 volume encryption: %s needs root_block_device { encrypted = true }", [rc.address])
}

root_encrypted(after) if {
	some b in list_or_empty(object.get(after, "root_block_device", []))
	b.encrypted == true
}

deny contains msg if {
	some rc in managed
	rc.type == "aws_instance"
	writes(rc)
	some b in list_or_empty(object.get(rc.change.after, "ebs_block_device", []))
	b.encrypted != true
	not excepted("IAT-ENC-01", rc.address)
	msg := sprintf("IAT-ENC-01 volume encryption: %s has an ebs_block_device without encrypted = true", [rc.address])
}

deny contains msg if {
	some rc in managed
	rc.type == "aws_ebs_volume"
	writes(rc)
	rc.change.after.encrypted != true
	not excepted("IAT-ENC-01", rc.address)
	msg := sprintf("IAT-ENC-01 volume encryption: %s is not encrypted", [rc.address])
}

# IAT-TAG-01 a non-empty Name tag on VPCs, subnets, security groups and instances
name_tagged_types := {"aws_vpc", "aws_subnet", "aws_security_group", "aws_instance"}

deny contains msg if {
	some rc in managed
	rc.type in name_tagged_types
	writes(rc)
	not has_name_tag(rc.change.after)
	not excepted("IAT-TAG-01", rc.address)
	msg := sprintf("IAT-TAG-01 resource name: %s has no Name tag", [rc.address])
}

has_name_tag(after) if {
	n := object.get(object.get(after, "tags", {}), "Name", "")
	is_string(n)
	n != ""
}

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
