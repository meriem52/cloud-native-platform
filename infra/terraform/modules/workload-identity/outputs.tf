output "role_arn" {
  description = "Rôle IAM associé au ServiceAccount."
  value       = aws_iam_role.this.arn
}
