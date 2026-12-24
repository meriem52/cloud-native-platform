# Stockage des sauvegardes Velero (ADR 0021) : bucket S3 chiffré par une clé KMS dédiée, versionné, sans
# accès public ni transport en clair, et identité Pod Identity du ServiceAccount velero/velero limitée à
# ce bucket et aux instantanés EBS.
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

locals {
  bucket_name = coalesce(var.bucket_name, "${var.name}-velero")
  ec2_arn     = "arn:${data.aws_partition.current.partition}:ec2:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}"
}

resource "aws_kms_key" "backup" {
  #checkov:skip=CKV2_AWS_64:Politique de clé par défaut du compte ; l'accès est délégué à IAM
  description             = "Chiffrement des sauvegardes Velero de ${var.cluster_name}"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  tags                    = var.tags
}

resource "aws_s3_bucket" "backup" {
  #checkov:skip=CKV_AWS_18:Accès tracés par CloudTrail (data events), pas de bucket de logs dédié
  #checkov:skip=CKV_AWS_144:Reprise régionale hors périmètre de dev (ADR 0021, limites)
  #checkov:skip=CKV2_AWS_62:Aucun consommateur d'événements S3 pour les sauvegardes
  bucket = local.bucket_name
  tags   = var.tags
}

resource "aws_s3_bucket_versioning" "backup" {
  bucket = aws_s3_bucket.backup.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "backup" {
  bucket = aws_s3_bucket.backup.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.backup.arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "backup" {
  bucket                  = aws_s3_bucket.backup.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "backup" {
  bucket = aws_s3_bucket.backup.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Velero supprime lui-même les sauvegardes expirées ; S3 nettoie au-delà (oubli, versions supprimées).
resource "aws_s3_bucket_lifecycle_configuration" "backup" {
  bucket = aws_s3_bucket.backup.id
  rule {
    id     = "expire-backups"
    status = "Enabled"
    filter {}
    expiration {
      days = var.retention_days
    }
    noncurrent_version_expiration {
      noncurrent_days = 7
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 2
    }
  }
}

data "aws_iam_policy_document" "bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.backup.arn, "${aws_s3_bucket.backup.arn}/*"]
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

resource "aws_s3_bucket_policy" "backup" {
  bucket = aws_s3_bucket.backup.id
  policy = data.aws_iam_policy_document.bucket.json
}

module "velero_identity" {
  source = "../workload-identity"

  cluster_name    = var.cluster_name
  namespace       = "velero"
  service_account = "velero"
  policy_statements = [
    {
      sid       = "DescribeVolumesAndSnapshots"
      actions   = ["ec2:DescribeVolumes", "ec2:DescribeSnapshots"]
      resources = ["*"]
    },
    {
      sid       = "SnapshotVolumes"
      actions   = ["ec2:CreateSnapshot", "ec2:CreateVolume", "ec2:CreateTags", "ec2:DeleteSnapshot"]
      resources = ["${local.ec2_arn}:volume/*", "arn:${data.aws_partition.current.partition}:ec2:${data.aws_region.current.region}::snapshot/*"]
    },
    {
      sid       = "ListBackupBucket"
      actions   = ["s3:ListBucket"]
      resources = [aws_s3_bucket.backup.arn]
    },
    {
      sid       = "ReadWriteBackups"
      actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts"]
      resources = ["${aws_s3_bucket.backup.arn}/*"]
    },
    {
      sid       = "UseBackupKey"
      actions   = ["kms:Encrypt", "kms:Decrypt", "kms:GenerateDataKey"]
      resources = [aws_kms_key.backup.arn]
    },
  ]
  tags = var.tags
}
