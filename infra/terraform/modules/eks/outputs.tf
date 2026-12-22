output "cluster_name" {
  description = "Nom du cluster."
  value       = aws_eks_cluster.this.name
}

output "cluster_endpoint" {
  description = "Endpoint de l'API Kubernetes."
  value       = aws_eks_cluster.this.endpoint
}

output "cluster_certificate_authority" {
  description = "Certificat de l'autorité du cluster (base64)."
  value       = aws_eks_cluster.this.certificate_authority[0].data
}

output "cluster_security_group_id" {
  description = "Groupe de sécurité créé par EKS pour le cluster."
  value       = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
}

output "karpenter_node_role_name" {
  description = "Rôle IAM des nœuds Karpenter (EC2NodeClass)."
  value       = aws_iam_role.karpenter_node.name
}

output "karpenter_node_role_arn" {
  description = "ARN du rôle IAM des nœuds Karpenter (iam:PassRole du contrôleur)."
  value       = aws_iam_role.karpenter_node.arn
}

output "karpenter_interruption_queue_arn" {
  description = "ARN de la file SQS des interruptions Spot."
  value       = aws_sqs_queue.karpenter_interruption.arn
}

output "karpenter_interruption_queue" {
  description = "File SQS des interruptions Spot pour Karpenter."
  value       = aws_sqs_queue.karpenter_interruption.name
}
