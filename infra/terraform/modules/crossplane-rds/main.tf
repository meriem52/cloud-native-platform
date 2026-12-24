# Socle AWS des bases en libre-service Crossplane (ADR 0025) : réseau imposé par la plateforme et identité
# du fournisseur provider-aws-rds, limitée aux instances RDS étiquetées managed-by=crossplane.
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

locals {
  rds_arn = "arn:${data.aws_partition.current.partition}:rds:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}"
}

resource "aws_db_subnet_group" "this" {
  name        = "${var.name}-crossplane"
  description = "Sous-réseaux de données des bases Crossplane de ${var.cluster_name}"
  subnet_ids  = var.subnet_ids
  tags        = var.tags
}

resource "aws_security_group" "db" {
  #checkov:skip=CKV2_AWS_5:Attaché aux instances RDS créées par Crossplane (EnvironmentConfig shopflow-rds), hors Terraform
  name_prefix = "${var.name}-crossplane-db-"
  description = "Bases PostgreSQL Crossplane de ${var.cluster_name}"
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name}-crossplane-db" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "postgres" {
  for_each                     = toset(var.allowed_security_group_ids)
  security_group_id            = aws_security_group.db.id
  description                  = "PostgreSQL depuis ${each.value}"
  referenced_security_group_id = each.value
  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
}

module "provider_identity" {
  source = "../workload-identity"

  cluster_name    = var.cluster_name
  namespace       = "crossplane-system"
  service_account = "provider-aws-rds"
  policy_statements = [
    {
      # Création seulement avec le tag managed-by=crossplane : le fournisseur ne peut créer qu'une base
      # qu'il étiquette, et ne gère ensuite que celles-là.
      sid       = "CreateTaggedInstances"
      actions   = ["rds:CreateDBInstance", "rds:AddTagsToResource"]
      resources = ["${local.rds_arn}:db:*", "${local.rds_arn}:subgrp:${aws_db_subnet_group.this.name}", "${local.rds_arn}:pg:*", "${local.rds_arn}:og:*"]
      conditions = [{
        test     = "StringEquals"
        variable = "aws:RequestTag/managed-by"
        values   = ["crossplane"]
      }]
    },
    {
      sid       = "ManageCrossplaneInstances"
      actions   = ["rds:ModifyDBInstance", "rds:DeleteDBInstance", "rds:RebootDBInstance", "rds:CreateDBSnapshot", "rds:RemoveTagsFromResource"]
      resources = ["${local.rds_arn}:db:*", "${local.rds_arn}:snapshot:*"]
      conditions = [{
        test     = "StringEquals"
        variable = "aws:ResourceTag/managed-by"
        values   = ["crossplane"]
      }]
    },
    {
      sid       = "ReadInstances"
      actions   = ["rds:DescribeDBInstances", "rds:ListTagsForResource"]
      resources = ["${local.rds_arn}:db:*"]
    },
  ]
  tags = var.tags
}
