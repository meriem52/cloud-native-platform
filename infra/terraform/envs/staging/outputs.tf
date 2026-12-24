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

output "external_secrets_role_arn" {
  description = "Rôle IAM du ServiceAccount external-secrets/external-secrets."
  value       = module.external_secrets_identity.role_arn
}

output "orders_db_secret_name" {
  description = "Secret Secrets Manager de connexion de la base orders (lu par External Secrets)."
  value       = module.orders_db.connection_secret_name
}

output "dns_zone_id" {
  description = "Zone Route53 du cluster."
  value       = module.platform_dns.zone_id
}

output "dns_name_servers" {
  description = "Serveurs de noms à déléguer depuis la zone parente (enregistrement NS)."
  value       = module.platform_dns.name_servers
}

output "external_dns_role_arn" {
  description = "Rôle IAM du ServiceAccount external-dns/external-dns."
  value       = module.platform_dns.external_dns_role_arn
}

output "cert_manager_role_arn" {
  description = "Rôle IAM du ServiceAccount cert-manager/cert-manager."
  value       = module.platform_dns.cert_manager_role_arn
}

output "load_balancer_controller_role_arn" {
  description = "Rôle IAM du ServiceAccount kube-system/aws-load-balancer-controller."
  value       = module.load_balancer_controller.role_arn
}

output "karpenter_controller_role_arn" {
  description = "Rôle IAM du ServiceAccount kube-system/karpenter."
  value       = module.karpenter.role_arn
}

output "karpenter_node_role_name" {
  description = "Rôle IAM des nœuds Karpenter (spec.role de l'EC2NodeClass du cluster)."
  value       = module.eks.karpenter_node_role_name
}

output "karpenter_interruption_queue" {
  description = "File SQS des interruptions (settings.interruptionQueue de l'add-on karpenter)."
  value       = module.eks.karpenter_interruption_queue
}

output "argocd_cluster" {
  description = "Enregistrement du cluster dans Argo CD, lu par scripts/argocd-cluster-add.sh (null si argocd_hub_principal_arns est vide)."
  value = one([for access in module.argocd_access : {
    cluster_name = module.eks.cluster_name
    server       = module.eks.cluster_endpoint
    ca_data      = module.eks.cluster_certificate_authority
    role_arn     = access.role_arn
  }])
}

output "velero_bucket" {
  description = "Bucket des sauvegardes Velero (deploy/platform/clusters/aws-staging/velero.yaml)."
  value       = module.backup.bucket_name
}

output "velero_role_arn" {
  description = "Rôle IAM du ServiceAccount velero/velero."
  value       = module.backup.velero_role_arn
}

output "crossplane" {
  description = "Réseau et identité des bases Crossplane (scripts/crossplane-environment.sh aws-staging)."
  value = {
    region               = var.region
    db_subnet_group_name = module.crossplane_rds.db_subnet_group_name
    security_group_id    = module.crossplane_rds.security_group_id
    provider_role_arn    = module.crossplane_rds.provider_role_arn
  }
}
