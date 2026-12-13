output "endpoint" {
  description = "Adresse de connexion (hôte:port)."
  value       = aws_db_instance.this.endpoint
}

output "master_user_secret_arn" {
  description = "Secret Secrets Manager contenant les identifiants administrateur (géré par RDS)."
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}

output "security_group_id" {
  description = "Groupe de sécurité de la base."
  value       = aws_security_group.db.id
}

output "kms_key_arn" {
  description = "Clé KMS de la base et de son secret."
  value       = aws_kms_key.db.arn
}
