output "vpc_id" {
  description = "VPC de l'environnement."
  value       = module.network.vpc_id
}

output "private_subnet_ids" {
  description = "Sous-réseaux privés."
  value       = module.network.private_subnet_ids
}

output "cluster_name" {
  description = "Cluster EKS."
  value       = module.eks.cluster_name
}

output "orders_db_endpoint" {
  description = "Endpoint PostgreSQL du service orders."
  value       = module.orders_db.endpoint
}

output "orders_role_arn" {
  description = "Rôle IAM du ServiceAccount shopflow/orders."
  value       = module.orders_identity.role_arn
}
