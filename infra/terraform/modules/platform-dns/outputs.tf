output "zone_id" {
  description = "Identifiant de la zone Route53."
  value       = aws_route53_zone.this.zone_id
}

output "zone_name" {
  description = "Nom de la zone (domaine du cluster)."
  value       = aws_route53_zone.this.name
}

output "name_servers" {
  description = "Serveurs de noms à déclarer (enregistrement NS) dans la zone parente pour déléguer le sous-domaine."
  value       = aws_route53_zone.this.name_servers
}

output "external_dns_role_arn" {
  description = "Rôle IAM du ServiceAccount d'external-dns."
  value       = module.external_dns_identity.role_arn
}

output "cert_manager_role_arn" {
  description = "Rôle IAM du ServiceAccount de cert-manager."
  value       = module.cert_manager_identity.role_arn
}
