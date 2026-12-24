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
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::shopflow-test-velero" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:eu-west-3:123456789012:key/mock" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
}

variables {
  name         = "shopflow-test"
  cluster_name = "shopflow-test"
}

run "encrypts_and_locks_down_the_bucket" {
  command = plan

  assert {
    condition     = aws_s3_bucket.backup.bucket == "shopflow-test-velero"
    error_message = "Nom de bucket inattendu."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.backup.rule).apply_server_side_encryption_by_default[0].sse_algorithm == "aws:kms"
    error_message = "Les sauvegardes doivent être chiffrées par KMS."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.backup.block_public_acls,
      aws_s3_bucket_public_access_block.backup.block_public_policy,
      aws_s3_bucket_public_access_block.backup.restrict_public_buckets,
    ])
    error_message = "Le bucket de sauvegarde ne doit jamais être public."
  }
}

run "binds_velero_service_account" {
  command = plan

  assert {
    condition     = module.velero_identity.association.namespace == "velero" && module.velero_identity.association.service_account == "velero"
    error_message = "Velero doit recevoir le rôle sur velero/velero."
  }

  assert {
    condition = alltrue([
      for s in module.velero_identity.statements : s.resources != ["*"] || alltrue([for a in s.actions : startswith(a, "ec2:Describe")])
    ])
    error_message = "Seules les actions Describe* EBS peuvent viser toutes les ressources."
  }
}

run "keeps_backups_longer_than_velero_ttl" {
  command = plan

  variables {
    retention_days = 7
  }

  expect_failures = [var.retention_days]
}
