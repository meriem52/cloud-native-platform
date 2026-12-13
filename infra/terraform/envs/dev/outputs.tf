output "vpc_id" {
  description = "VPC de l'environnement."
  value       = module.network.vpc_id
}

output "private_subnet_ids" {
  description = "Sous-réseaux privés."
  value       = module.network.private_subnet_ids
}
