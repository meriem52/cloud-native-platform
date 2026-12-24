# Bootstrap du backend d'état Terraform : bucket S3 chiffré par KMS, versionné, privé.
# Appliqué une seule fois par compte, avec un état local (voir README).

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      project    = "shopflow"
      managed-by = "terraform"
      component  = "tfstate"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  bucket_name = "${var.name_prefix}-tfstate-${data.aws_caller_identity.current.account_id}-${var.region}"
}

# Politique de clé KMS : dans une key policy, "Resource = *" désigne la clé elle-même.
data "aws_iam_policy_document" "kms" {
  #checkov:skip=CKV_AWS_111:Key policy, la ressource "*" est la clé elle-même
  #checkov:skip=CKV_AWS_356:Key policy, la ressource "*" est la clé elle-même
  #checkov:skip=CKV_AWS_109:Administration de la clé réservée au compte propriétaire
  statement {
    sid       = "AccountAdministration"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }
}

resource "aws_kms_key" "state" {
  description             = "Chiffrement des états Terraform ShopFlow"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.kms.json
}

resource "aws_kms_alias" "state" {
  name          = "alias/${var.name_prefix}-tfstate"
  target_key_id = aws_kms_key.state.key_id
}

resource "aws_s3_bucket" "state" {
  #checkov:skip=CKV_AWS_18:Accès au bucket d'état tracés par CloudTrail (data events), pas de bucket de logs dédié
  #checkov:skip=CKV_AWS_144:Bucket d'état mono-région versionné ; la réplication inter-région n'apporte rien ici
  #checkov:skip=CKV2_AWS_62:Aucun consommateur d'événements S3 pour l'état Terraform
  bucket = local.bucket_name

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.state.arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "expire-noncurrent-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# Refuse tout accès non chiffré en transit.
data "aws_iam_policy_document" "state" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/*",
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state.json
}

# Identité fédérée GitHub Actions -> AWS (aucune clé longue durée dans le dépôt).
module "github_oidc" {
  source = "../modules/github-oidc"

  repository        = var.github_repository
  state_bucket_arn  = aws_s3_bucket.state.arn
  state_kms_key_arn = aws_kms_key.state.arn
}

# FinOps (J56, ADR 0024) : tags de répartition des coûts activés une fois par compte, pour que Cost
# Explorer et les rapports de facturation ventilent par environnement, équipe et centre de coût.
# Un tag n'est activable qu'après être apparu sur une ressource facturée (jusqu'à 24 h).
resource "aws_ce_cost_allocation_tag" "this" {
  for_each = toset(var.cost_allocation_tags)

  tag_key = each.value
  status  = "Active"
}
