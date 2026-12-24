output "endpoint" {
  description = "Adresse de connexion (hôte:port)."
  value       = aws_db_instance.this.endpoint
}

output "connection_secret_arn" {
  description = "Secret Secrets Manager de connexion (JSON : username, password, host, port, dbname)."
  value       = aws_secretsmanager_secret.connection.arn
}

output "connection_secret_name" {
  description = "Nom du secret de connexion, référencé par l'ExternalSecret du service."
  value       = aws_secretsmanager_secret.connection.name
}

output "security_group_id" {
  description = "Groupe de sécurité de la base."
  value       = aws_security_group.db.id
}

output "kms_key_arn" {
  description = "Clé KMS de la base et de son secret."
  value       = aws_kms_key.db.arn
}
