output "role_arn" {
  description = "Rôle assumé par Argo CD (awsAuthConfig.roleARN du Secret de cluster)."
  value       = aws_iam_role.deployer.arn
}
