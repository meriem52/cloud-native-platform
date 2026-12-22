output "role_arn" {
  description = "Rôle IAM du ServiceAccount du contrôleur."
  value       = module.identity.role_arn
}

output "association" {
  description = "Association Pod Identity (namespace, ServiceAccount, rôle)."
  value       = module.identity.association
}
