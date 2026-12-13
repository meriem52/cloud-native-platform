output "vpc_id" {
  description = "ID du VPC."
  value       = aws_vpc.this.id
}

output "vpc_cidr_block" {
  description = "CIDR du VPC."
  value       = aws_vpc.this.cidr_block
}

output "public_subnet_ids" {
  description = "Sous-réseaux publics (load balancers)."
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "Sous-réseaux privés (nœuds et pods EKS)."
  value       = aws_subnet.private[*].id
}

output "data_subnet_ids" {
  description = "Sous-réseaux isolés (RDS)."
  value       = aws_subnet.data[*].id
}

output "nat_gateway_count" {
  description = "Nombre de NAT gateways créées."
  value       = length(aws_nat_gateway.this)
}
