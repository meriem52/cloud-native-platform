# Règles de sécurité des modules Terraform AWS (conftest, parseur hcl2, un fichier .tf à la fois).
# Une valeur calculée ("${var.x}") n'est pas jugée ici : les tests `terraform test` des modules
# vérifient les valeurs effectives. Seules les valeurs littérales et les attributs absents sont refusés.
package main

import rego.v1

resources(type) := object.get(input, ["resource", type], {})

instances(type) := [{"name": name, "body": body} |
	some name, blocks in resources(type)
	some body in blocks
]


deny contains msg if {
	some r in instances("aws_db_instance")
	not r.body.storage_encrypted == true
	msg := sprintf("aws_db_instance.%s : storage_encrypted doit valoir true", [r.name])
}

deny contains msg if {
	some r in instances("aws_db_instance")
	r.body.publicly_accessible == true
	msg := sprintf("aws_db_instance.%s : une base ne doit jamais être publique", [r.name])
}

deny contains msg if {
	some r in instances("aws_db_instance")
	not r.body.backup_retention_period
	msg := sprintf("aws_db_instance.%s : backup_retention_period doit être défini", [r.name])
}

deny contains msg if {
	some r in instances("aws_kms_key")
	not r.body.enable_key_rotation == true
	msg := sprintf("aws_kms_key.%s : enable_key_rotation doit valoir true", [r.name])
}

deny contains msg if {
	some r in instances("aws_eks_cluster")
	not r.body.encryption_config
	msg := sprintf("aws_eks_cluster.%s : les secrets doivent être chiffrés par KMS (encryption_config)", [r.name])
}

deny contains msg if {
	some r in instances("aws_eks_cluster")
	not "audit" in object.get(r.body, "enabled_cluster_log_types", [])
	msg := sprintf("aws_eks_cluster.%s : le journal d'audit du plan de contrôle doit être activé", [r.name])
}

deny contains msg if {
	some r in instances("aws_eks_cluster")
	some vpc in r.body.vpc_config
	vpc.endpoint_public_access == true
	"0.0.0.0/0" in object.get(vpc, "public_access_cidrs", ["0.0.0.0/0"])
	msg := sprintf("aws_eks_cluster.%s : API publique ouverte à tout Internet", [r.name])
}

deny contains msg if {
	some r in instances("aws_vpc_security_group_ingress_rule")
	r.body.cidr_ipv4 == "0.0.0.0/0"
	not r.body.from_port == 443
	msg := sprintf("aws_vpc_security_group_ingress_rule.%s : seul le port 443 peut être ouvert à Internet", [r.name])
}

deny contains msg if {
	some r in instances("aws_security_group")
	some rule in object.get(r.body, "ingress", [])
	"0.0.0.0/0" in object.get(rule, "cidr_blocks", [])
	msg := sprintf("aws_security_group.%s : règle ingress en ligne ouverte à Internet", [r.name])
}

deny contains msg if {
	some r in instances("aws_s3_bucket")
	count(instances("aws_s3_bucket_public_access_block")) == 0
	msg := sprintf("aws_s3_bucket.%s : un aws_s3_bucket_public_access_block doit accompagner le bucket", [r.name])
}

deny contains msg if {
	some r in instances("aws_s3_bucket")
	count(instances("aws_s3_bucket_server_side_encryption_configuration")) == 0
	msg := sprintf("aws_s3_bucket.%s : chiffrement côté serveur obligatoire", [r.name])
}

deny contains msg if {
	some r in instances("aws_s3_bucket_public_access_block")
	some attr in ["block_public_acls", "block_public_policy", "ignore_public_acls", "restrict_public_buckets"]
	not r.body[attr] == true
	msg := sprintf("aws_s3_bucket_public_access_block.%s : %s doit valoir true", [r.name, attr])
}

deny contains msg if {
	some r in instances("aws_sqs_queue")
	not r.body.sqs_managed_sse_enabled == true
	not r.body.kms_master_key_id
	msg := sprintf("aws_sqs_queue.%s : la file doit être chiffrée", [r.name])
}

deny contains msg if {
	some r in instances("aws_cloudwatch_log_group")
	not r.body.retention_in_days
	msg := sprintf("aws_cloudwatch_log_group.%s : retention_in_days doit être défini (coût, conformité)", [r.name])
}

deny contains msg if {
	some r in instances("aws_iam_policy")
	some statement in json.unmarshal(r.body.policy).Statement
	statement.Effect == "Allow"
	statement.Action == "*"
	statement.Resource == "*"
	msg := sprintf("aws_iam_policy.%s : Action \"*\" sur Resource \"*\" interdit", [r.name])
}

# Toute configuration de provider AWS pose des tags par défaut (coûts, propriétaire).
deny contains msg if {
	some provider in object.get(object.get(input, "provider", {}), "aws", [])
	not provider.default_tags
	msg := "provider aws : default_tags obligatoire"
}
