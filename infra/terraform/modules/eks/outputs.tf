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

output "karpenter_interruption_queue" {
  description = "File SQS des interruptions Spot pour Karpenter."
  value       = aws_sqs_queue.karpenter_interruption.name
}
