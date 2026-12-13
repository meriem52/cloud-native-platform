output "state_bucket" {
  description = "Bucket S3 à utiliser dans les blocs backend des environnements."
  value       = aws_s3_bucket.state.bucket
}

output "kms_key_arn" {
  description = "Clé KMS de chiffrement des états."
  value       = aws_kms_key.state.arn
}
