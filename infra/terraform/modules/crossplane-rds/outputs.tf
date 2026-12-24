output "db_subnet_group_name" {
  description = "Groupe de sous-réseaux des bases (EnvironmentConfig shopflow-rds)."
  value       = aws_db_subnet_group.this.name
}

output "security_group_id" {
  description = "Groupe de sécurité des bases (EnvironmentConfig shopflow-rds)."
  value       = aws_security_group.db.id
}

output "provider_role_arn" {
  description = "Rôle IAM du ServiceAccount crossplane-system/provider-aws-rds."
  value       = module.provider_identity.role_arn
}
