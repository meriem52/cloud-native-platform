output "bucket_name" {
  description = "Bucket des sauvegardes Velero (deploy/platform/clusters/<cluster>/velero.yaml)."
  value       = aws_s3_bucket.backup.bucket
}

output "kms_key_arn" {
  description = "Clé KMS des sauvegardes."
  value       = aws_kms_key.backup.arn
}

output "velero_role_arn" {
  description = "Rôle IAM du ServiceAccount velero/velero."
  value       = module.velero_identity.role_arn
}
