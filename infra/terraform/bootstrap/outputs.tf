output "state_bucket" {
  description = "Bucket S3 à utiliser dans les blocs backend des environnements."
  value       = aws_s3_bucket.state.bucket
}

output "kms_key_arn" {
  description = "Clé KMS de chiffrement des états."
  value       = aws_kms_key.state.arn
}

output "github_plan_role_arn" {
  description = "Variable GitHub AWS_PLAN_ROLE_ARN."
  value       = module.github_oidc.plan_role_arn
}

output "github_apply_role_arn" {
  description = "Rôle de l'environnement GitHub protégé aws-dev."
  value       = module.github_oidc.apply_role_arn
}
