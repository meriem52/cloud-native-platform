output "role_arn" {
  description = "Rôle IAM du ServiceAccount du contrôleur."
  value       = module.identity.role_arn
}

output "policy_arn" {
  description = "Politique IAM de référence attachée au rôle."
  value       = aws_iam_policy.this.arn
}

output "association" {
  description = "Association Pod Identity (namespace, ServiceAccount, rôle)."
  value       = module.identity.association
}
