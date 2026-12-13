output "plan_role_arn" {
  description = "Rôle à renseigner dans la variable GitHub AWS_PLAN_ROLE_ARN."
  value       = aws_iam_role.plan.arn
}

output "apply_role_arn" {
  description = "Rôle à renseigner dans l'environnement GitHub protégé."
  value       = aws_iam_role.apply.arn
}
