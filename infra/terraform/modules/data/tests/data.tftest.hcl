# random reste réel : le mock ne gère pas encore les ressources éphémères (aucun appel réseau).
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:eu-west-3:123456789012:key/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
}

variables {
  name                       = "shopflow-test-orders"
  vpc_id                     = "vpc-12345678"
  subnet_ids                 = ["subnet-a", "subnet-b", "subnet-c"]
  allowed_security_group_ids = ["sg-eksnodes"]
}

run "secure_by_default" {
  command = plan

  assert {
    condition     = aws_db_instance.this.storage_encrypted && !aws_db_instance.this.publicly_accessible
    error_message = "Base chiffrée et non publique attendue."
  }

  assert {
    condition     = aws_db_instance.this.password == null && aws_db_instance.this.password_wo_version == 1
    error_message = "Le mot de passe doit passer par l'attribut write-only, jamais par l'état Terraform."
  }

  assert {
    condition     = aws_secretsmanager_secret.connection.name == "shopflow-test-orders/connection" && aws_secretsmanager_secret_version.connection.secret_string == null
    error_message = "Le secret de connexion doit être écrit en write-only, sous un nom stable."
  }

  assert {
    condition     = one([for p in aws_db_parameter_group.this.parameter : p.value if p.name == "rds.force_ssl"]) == "1"
    error_message = "TLS doit être obligatoire."
  }

  assert {
    condition     = aws_db_instance.this.iam_database_authentication_enabled
    error_message = "L'authentification IAM doit être activée."
  }
}

run "resilient_by_default" {
  command = plan

  assert {
    condition     = aws_db_instance.this.multi_az && aws_db_instance.this.deletion_protection && aws_db_instance.this.backup_retention_period == 14
    error_message = "Multi-AZ, protection contre la suppression et 14 jours de sauvegarde attendus."
  }

  assert {
    condition     = aws_db_instance.this.performance_insights_enabled && aws_db_instance.this.monitoring_interval == 30
    error_message = "Performance Insights et Enhanced Monitoring attendus."
  }
}

run "only_allowed_security_groups" {
  command = plan

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.postgres) == 1 && aws_vpc_security_group_ingress_rule.postgres["sg-eksnodes"].from_port == 5432
    error_message = "Seuls les groupes autorisés accèdent au port 5432."
  }
}

run "rejects_short_backup_retention" {
  command = plan

  variables {
    backup_retention_days = 1
  }

  expect_failures = [var.backup_retention_days]
}
