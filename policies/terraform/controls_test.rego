# conftest verify --policy policies/terraform
package main

import rego.v1

tags_ok := {
	"Application": "orders", "Environment": "test", "Owner": "team-orders", "CostCentre": "CC-1",
	"DataClassification": "internal", "ManagedBy": "terraform", "Ticket": "ENV-30", "ExpiryDate": "2027-06-30",
}

mod := "module.environment.module.storage[\"data\"]"

bucket(tags) := {
	"address": sprintf("%s.aws_s3_bucket.this", [mod]), "module_address": mod, "mode": "managed",
	"type": "aws_s3_bucket", "change": {"actions": ["create"], "after": {"bucket": "orders-test-data-use1", "tags_all": tags}},
}

pab(flag) := {
	"address": sprintf("%s.aws_s3_bucket_public_access_block.this", [mod]), "module_address": mod, "mode": "managed",
	"type": "aws_s3_bucket_public_access_block", "change": {"actions": ["create"], "after": {
		"block_public_acls": true, "block_public_policy": flag, "ignore_public_acls": true, "restrict_public_buckets": true,
	}},
}

sse := {
	"address": sprintf("%s.aws_s3_bucket_server_side_encryption_configuration.this", [mod]), "module_address": mod,
	"mode": "managed", "type": "aws_s3_bucket_server_side_encryption_configuration",
	"change": {"actions": ["create"], "after": {"rule": [{"apply_server_side_encryption_by_default": [{"sse_algorithm": "AES256"}]}]}},
}

test_compliant_bucket_passes if {
	count(deny) == 0 with input as {"resource_changes": [bucket(tags_ok), pab(true), sse]}
}

test_partial_public_access_block_denied if {
	some m in deny with input as {"resource_changes": [bucket(tags_ok), pab(false), sse]}
	startswith(m, "S3-01")
}

test_missing_encryption_denied if {
	some m in deny with input as {"resource_changes": [bucket(tags_ok), pab(true)]}
	startswith(m, "ENC-01")
}

test_missing_tag_denied if {
	some m in deny with input as {"resource_changes": [bucket(object.remove(tags_ok, ["Ticket"])), pab(true), sse]}
	contains(m, "TAG-01")
	contains(m, "Ticket")
}

test_non_prod_without_expiry_denied if {
	some m in deny with input as {"resource_changes": [bucket(object.remove(tags_ok, ["ExpiryDate"])), pab(true), sse]}
	contains(m, "no ExpiryDate")
}

test_shared_tier_needs_no_expiry if {
	t := object.union(object.remove(tags_ok, ["ExpiryDate"]), {"Environment": "shared"})
	count(deny) == 0 with input as {"resource_changes": [bucket(t), pab(true), sse]}
}

del(env) := {"address": "aws_s3_bucket.x", "mode": "managed", "type": "aws_s3_bucket", "change": {
	"actions": ["delete"], "before": {"tags_all": {"Environment": env}}, "after": null,
}}

test_delete_on_shared_denied_and_on_test_warned if {
	some d in deny with input as {"resource_changes": [del("shared")]}
	startswith(d, "DEL-01")
	count(deny) == 0 with input as {"resource_changes": [del("test")]}
	some w in warn with input as {"resource_changes": [del("test")]}
	startswith(w, "DEL-01")
}

url := {
	"address": "aws_lambda_function_url.svc[0]", "mode": "managed", "type": "aws_lambda_function_url",
	"change": {"actions": ["create"], "after": {"authorization_type": "NONE"}},
}

test_public_function_url_denied_without_exception if {
	some m in deny with input as {"resource_changes": [url]}
	startswith(m, "EXP-01")
}

test_valid_exception_waives_and_is_reported if {
	ex := [{"id": "X-1", "control": "EXP-01", "address": "aws_lambda_function_url.svc[0]", "expires": "2200-01-01", "approved_by": "Platform"}]
	count(deny) == 0 with input as {"resource_changes": [url]} with data.exceptions as ex
	some w in warn with input as {"resource_changes": [url]} with data.exceptions as ex
	startswith(w, "EXCEPTION X-1 in use")
}

test_expired_exception_no_longer_waives if {
	ex := [{"id": "X-1", "control": "EXP-01", "address": "aws_lambda_function_url.svc[0]", "expires": "2001-01-01", "approved_by": "Platform"}]
	some m in deny with input as {"resource_changes": [url]} with data.exceptions as ex
	startswith(m, "EXP-01")
}

test_iam_wildcard_denied if {
	p := {"address": "aws_iam_role_policy.p", "mode": "managed", "type": "aws_iam_role_policy", "change": {
		"actions": ["create"],
		"after": {"policy": "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"*\",\"Resource\":\"*\"}]}"},
	}}
	some m in deny with input as {"resource_changes": [p]}
	startswith(m, "IAM-01")
}

secret_version(after) := {"address": "aws_secretsmanager_secret_version.db", "mode": "managed",
	"type": "aws_secretsmanager_secret_version", "change": {"actions": ["create"], "after": after}}

test_secret_value_in_terraform_denied if {
	some m in deny with input as {"resource_changes": [secret_version({"secret_string": "hunter2"})]}
	startswith(m, "SEC-01")
}

test_write_only_secret_value_allowed if {
	count(deny) == 0 with input as {"resource_changes": [secret_version({"secret_string": null, "secret_string_wo_version": 1})]}
}

test_securestring_with_value_denied if {
	p := {"address": "aws_ssm_parameter.p", "mode": "managed", "type": "aws_ssm_parameter",
		"change": {"actions": ["create"], "after": {"type": "SecureString", "value": "x"}}}
	some m in deny with input as {"resource_changes": [p]}
	startswith(m, "SEC-02")
}

test_plain_string_parameter_allowed if {
	p := {"address": "aws_ssm_parameter.p", "mode": "managed", "type": "aws_ssm_parameter",
		"change": {"actions": ["create"], "after": {"type": "String", "value": "INFO"}}}
	count(deny) == 0 with input as {"resource_changes": [p]}
}

secret(after, unknown) := {"address": "aws_secretsmanager_secret.s", "mode": "managed", "type": "aws_secretsmanager_secret",
	"change": {"actions": ["create"], "after": after, "after_unknown": unknown}}

test_secret_without_customer_key_denied if {
	some m in deny with input as {"resource_changes": [secret({"name": "/a/b/c"}, {})]}
	startswith(m, "ENC-02")
	some n in deny with input as {"resource_changes": [secret({"name": "/a/b/c", "kms_key_id": "alias/aws/secretsmanager"}, {})]}
	startswith(n, "ENC-02")
}

test_secret_with_key_created_in_same_plan_allowed if {
	count(deny) == 0 with input as {"resource_changes": [secret({"name": "/a/b/c"}, {"kms_key_id": true})]}
}


# ---------------------------------------------------------------- IAT-* sandbox controls

ntags := {
	"Application": "sandbox-app", "Environment": "sandbox", "Owner": "o", "CostCentre": "CC", "DataClassification": "none",
	"ManagedBy": "terraform", "Ticket": "IN-1", "ExpiryDate": "2027-03-31",
}

res(type, after) := {"address": sprintf("%s.this", [type]), "mode": "managed", "type": type, "change": {"actions": ["create"], "after": after}}

good_instance := res("aws_instance", {
	"tags": {"Name": "sandbox-app-node"}, "tags_all": ntags, "associate_public_ip_address": false,
	"root_block_device": [{"encrypted": true}],
})

test_compliant_instance_passes if {
	count(deny) == 0 with input as {"resource_changes": [good_instance]}
}

test_instance_public_ip_denied if {
	i := res("aws_instance", {"tags": {"Name": "n"}, "tags_all": ntags, "associate_public_ip_address": true, "root_block_device": [{"encrypted": true}]})
	some m in deny with input as {"resource_changes": [i]}
	startswith(m, "IAT-NET-02")
}

test_subnet_auto_public_ip_denied if {
	s := res("aws_subnet", {"tags": {"Name": "n"}, "tags_all": ntags, "map_public_ip_on_launch": true})
	some m in deny with input as {"resource_changes": [s]}
	startswith(m, "IAT-NET-02")
}

test_unencrypted_root_denied if {
	i := res("aws_instance", {"tags": {"Name": "n"}, "tags_all": ntags, "root_block_device": [{"encrypted": false}]})
	some m in deny with input as {"resource_changes": [i]}
	startswith(m, "IAT-ENC-01")
}

test_missing_root_block_denied if {
	i := res("aws_instance", {"tags": {"Name": "n"}, "tags_all": ntags})
	some m in deny with input as {"resource_changes": [i]}
	startswith(m, "IAT-ENC-01")
}

test_unencrypted_ebs_volume_denied if {
	v := res("aws_ebs_volume", {"tags_all": ntags, "encrypted": false})
	some m in deny with input as {"resource_changes": [v]}
	startswith(m, "IAT-ENC-01")
}

test_sg_ingress_internal_passes if {
	g := res("aws_security_group", {"tags": {"Name": "n"}, "tags_all": ntags, "ingress": [{"cidr_blocks": ["10.0.0.0/16"], "ipv6_cidr_blocks": null}]})
	count(deny) == 0 with input as {"resource_changes": [g]}
}

test_sg_ingress_anywhere_denied if {
	g := res("aws_security_group", {"tags": {"Name": "n"}, "tags_all": ntags, "ingress": [{"cidr_blocks": ["0.0.0.0/0"]}]})
	some m in deny with input as {"resource_changes": [g]}
	startswith(m, "IAT-NET-01")
}

test_sg_ingress_ipv6_anywhere_denied if {
	g := res("aws_security_group", {"tags": {"Name": "n"}, "tags_all": ntags, "ingress": [{"ipv6_cidr_blocks": ["::/0"]}]})
	some m in deny with input as {"resource_changes": [g]}
	startswith(m, "IAT-NET-01")
}

test_ingress_rule_resource_anywhere_denied if {
	r := res("aws_vpc_security_group_ingress_rule", {"tags_all": ntags, "cidr_ipv4": "0.0.0.0/0"})
	some m in deny with input as {"resource_changes": [r]}
	startswith(m, "IAT-NET-01")
}

test_missing_name_tag_denied if {
	v := res("aws_vpc", {"tags": {}, "tags_all": ntags})
	some m in deny with input as {"resource_changes": [v]}
	startswith(m, "IAT-TAG-01")
}
