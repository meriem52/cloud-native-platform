package main

import rego.v1

test_encrypted_private_database_passes if {
	count(deny) == 0 with input as {"resource": {"aws_db_instance": {"this": [{
		"storage_encrypted": true,
		"publicly_accessible": false,
		"backup_retention_period": "${var.backup_retention_days}",
	}]}}}
}

test_public_unencrypted_database_is_denied if {
	result := deny with input as {"resource": {"aws_db_instance": {"db": [{
		"publicly_accessible": true,
		"backup_retention_period": 7,
	}]}}}
	count(result) == 2
}

test_kms_key_without_rotation_is_denied if {
	count(deny) == 1 with input as {"resource": {"aws_kms_key": {"k": [{"description": "x"}]}}}
}

test_eks_cluster_open_to_internet_is_denied if {
	result := deny with input as {"resource": {"aws_eks_cluster": {"this": [{
		"encryption_config": [{}],
		"enabled_cluster_log_types": ["api", "audit"],
		"vpc_config": [{"endpoint_public_access": true}],
	}]}}}
	result == {"aws_eks_cluster.this : API publique ouverte à tout Internet"}
}

test_eks_cluster_with_restricted_endpoint_passes if {
	count(deny) == 0 with input as {"resource": {"aws_eks_cluster": {"this": [{
		"encryption_config": [{}],
		"enabled_cluster_log_types": ["audit"],
		"vpc_config": [{"endpoint_public_access": true, "public_access_cidrs": ["203.0.113.0/24"]}],
	}]}}}
}

test_ssh_open_to_internet_is_denied if {
	count(deny) == 1 with input as {"resource": {"aws_vpc_security_group_ingress_rule": {"ssh": [{
		"cidr_ipv4": "0.0.0.0/0",
		"from_port": 22,
	}]}}}
}

test_https_open_to_internet_passes if {
	count(deny) == 0 with input as {"resource": {"aws_vpc_security_group_ingress_rule": {"https": [{
		"cidr_ipv4": "0.0.0.0/0",
		"from_port": 443,
	}]}}}
}

test_bucket_without_guards_is_denied if {
	count(deny) == 2 with input as {"resource": {"aws_s3_bucket": {"state": [{"bucket": "x"}]}}}
}

test_wildcard_iam_policy_is_denied if {
	count(deny) == 1 with input as {"resource": {"aws_iam_policy": {"admin": [{
		"policy": "{\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"*\",\"Resource\":\"*\"}]}",
	}]}}}
}

test_provider_without_default_tags_is_denied if {
	count(deny) == 1 with input as {"provider": {"aws": [{"region": "eu-west-3"}]}}
}
