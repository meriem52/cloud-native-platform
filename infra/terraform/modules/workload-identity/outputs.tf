output "role_arn" {
  description = "Rôle IAM associé au ServiceAccount."
  value       = aws_iam_role.this.arn
}

output "association" {
  description = "Association Pod Identity (namespace, ServiceAccount, rôle)."
  value = {
    namespace       = aws_eks_pod_identity_association.this.namespace
    service_account = aws_eks_pod_identity_association.this.service_account
    role_arn        = aws_iam_role.this.arn
  }
}

output "statements" {
  description = "Statements IAM effectivement accordés (relus par les tests des modules appelants)."
  value       = var.policy_statements
}

output "managed_policy_arns" {
  description = "Politiques gérées attachées au rôle, par nom."
  value       = { for k, a in aws_iam_role_policy_attachment.managed : k => a.policy_arn }
}
