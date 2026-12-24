mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-3" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
}

variables {
  name                       = "shopflow-test"
  cluster_name               = "shopflow-test"
  vpc_id                     = "vpc-0123456789abcdef0"
  subnet_ids                 = ["subnet-a", "subnet-b"]
  allowed_security_group_ids = ["sg-cluster"]
}

run "names_the_subnet_group_for_the_environment_config" {
  command = plan

  assert {
    condition     = aws_db_subnet_group.this.name == "shopflow-test-crossplane"
    error_message = "Le nom du groupe de sous-réseaux doit suivre <name>-crossplane (EnvironmentConfig)."
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.postgres) == 1 && aws_vpc_security_group_ingress_rule.postgres["sg-cluster"].from_port == 5432
    error_message = "Seul le cluster doit joindre les bases, sur 5432."
  }
}

run "scopes_the_provider_to_crossplane_tagged_instances" {
  command = plan

  assert {
    condition     = module.provider_identity.association.namespace == "crossplane-system" && module.provider_identity.association.service_account == "provider-aws-rds"
    error_message = "Le rôle doit être lié au ServiceAccount du fournisseur."
  }

  assert {
    condition = alltrue([
      for s in module.provider_identity.statements :
      s.sid == "ReadInstances" || anytrue([for c in s.conditions : contains(c.values, "crossplane")])
    ])
    error_message = "Toute écriture RDS doit être conditionnée au tag managed-by=crossplane."
  }
}

run "requires_two_zones" {
  command = plan

  variables {
    subnet_ids = ["subnet-a"]
  }

  expect_failures = [var.subnet_ids]
}
