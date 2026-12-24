locals {
  environment = "dev"
  tags = {
    project     = "shopflow"
    environment = local.environment
    managed-by  = "terraform"
    repository  = "github.com/meriem52/cloud-native-platform"
    # Répartition des coûts (ADR 0024) : mêmes clés que les labels Kubernetes shopflow.io/*.
    team        = "platform"
    cost-center = "shopflow"
  }
}

module "network" {
  source = "../../modules/network"

  name               = "shopflow-${local.environment}"
  cluster_name       = var.cluster_name
  cidr_block         = "10.20.0.0/16"
  azs                = var.azs
  single_nat_gateway = true # dev : une seule NAT gateway pour limiter les coûts
  tags               = local.tags
}

module "eks" {
  source = "../../modules/eks"

  cluster_name         = var.cluster_name
  subnet_ids           = module.network.private_subnet_ids
  admin_principal_arns = var.admin_principal_arns
  # API privée sauf pour ces CIDR (ex. sortie NAT de l'Argo CD central s'il est hors du VPC).
  endpoint_public_access_cidrs = var.api_public_access_cidrs
  system_node_group = {
    instance_types = ["t4g.large"]
    min_size       = 2
    max_size       = 3
    desired_size   = 2
    capacity_type  = "SPOT" # dev : coût réduit
  }
  tags = local.tags
}

module "orders_db" {
  #checkov:skip=CKV_AWS_157:Environnement de dev, une seule zone pour limiter les coûts (Multi-AZ par défaut dans le module)
  #checkov:skip=CKV_AWS_293:Environnement de dev jetable (protection contre la suppression par défaut dans le module)
  source = "../../modules/data"

  name                       = "shopflow-${local.environment}-orders"
  vpc_id                     = module.network.vpc_id
  subnet_ids                 = module.network.data_subnet_ids
  allowed_security_group_ids = [module.eks.cluster_security_group_id]
  instance_class             = "db.t4g.micro"
  multi_az                   = false # dev
  backup_retention_days      = 7
  deletion_protection        = false # dev : environnement jetable
  tags                       = local.tags
}

# External Secrets Operator lit les secrets des services dans Secrets Manager (Pod Identity) et les
# projette en Secrets Kubernetes : uniquement les secrets listés ci-dessous.
module "external_secrets_identity" {
  source = "../../modules/workload-identity"

  cluster_name    = module.eks.cluster_name
  namespace       = "external-secrets"
  service_account = "external-secrets"
  policy_statements = [
    {
      sid       = "ReadServiceSecrets"
      actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
      resources = [module.orders_db.connection_secret_arn, aws_secretsmanager_secret.jenkins.arn]
    },
    {
      sid       = "DecryptServiceSecrets"
      actions   = ["kms:Decrypt"]
      resources = [module.orders_db.kms_key_arn, aws_kms_key.ci_secrets.arn]
    },
  ]
  tags = local.tags
}

# Sauvegardes Velero (ADR 0021) : bucket S3 chiffré et identité velero/velero (instantanés EBS).
module "backup" {
  source = "../../modules/backup"

  name         = "shopflow-${local.environment}"
  cluster_name = module.eks.cluster_name
  tags         = local.tags
}

# Secrets de Jenkins (compte admin, jeton GitHub) : conteneur créé ici, valeur posée hors Git
# (ci/jenkins/kubernetes/external-secrets.yaml), lue par External Secrets.
resource "aws_kms_key" "ci_secrets" {
  #checkov:skip=CKV2_AWS_64:Politique de clé par défaut du compte ; l'accès est délégué à IAM
  description             = "Chiffrement des secrets de la CI (Jenkins)"
  enable_key_rotation     = true
  deletion_window_in_days = 30
}

resource "aws_secretsmanager_secret" "jenkins" {
  #checkov:skip=CKV2_AWS_57:Identifiants saisis à la main ; rotation suivie par la procédure de docs/runbooks/jenkins.md
  name                    = "shopflow-ci/jenkins"
  description             = "Jenkins : admin-user, admin-password, github-token"
  kms_key_id              = aws_kms_key.ci_secrets.arn
  recovery_window_in_days = 7
}

# Bases PostgreSQL en libre-service par Crossplane (ADR 0025) : réseau imposé et identité du fournisseur.
module "crossplane_rds" {
  source = "../../modules/crossplane-rds"

  name                       = "shopflow-${local.environment}"
  cluster_name               = module.eks.cluster_name
  vpc_id                     = module.network.vpc_id
  subnet_ids                 = module.network.data_subnet_ids
  allowed_security_group_ids = [module.eks.cluster_security_group_id]
  tags                       = local.tags
}

# DNS public du cluster : zone déléguée, external-dns et cert-manager (DNS-01) avec Pod Identity.
# Après apply, déclarer les serveurs de noms (output dns_name_servers) dans la zone parente.
module "platform_dns" {
  source = "../../modules/platform-dns"

  cluster_name  = module.eks.cluster_name
  domain_name   = var.domain_name
  force_destroy = true # dev : environnement jetable
  tags          = local.tags
}

# AWS Load Balancer Controller : crée le NLB public du Gateway Envoy (add-on aws-load-balancer-controller,
# profil aws). La version de la politique IAM suit l'appVersion du chart épinglé.
module "load_balancer_controller" {
  source = "../../modules/load-balancer-controller"

  cluster_name       = module.eks.cluster_name
  controller_version = "v3.8.0"
  tags               = local.tags
}

# Contrôleur Karpenter (add-on karpenter, profil aws) : il crée les nœuds des applications. Les politiques
# IAM suivent la version du chart épinglé.
module "karpenter" {
  source = "../../modules/karpenter"

  cluster_name           = module.eks.cluster_name
  controller_version     = "1.15.5"
  node_role_arn          = module.eks.karpenter_node_role_arn
  interruption_queue_arn = module.eks.karpenter_interruption_queue_arn
  tags                   = local.tags
}

# Accès de l'Argo CD central au cluster (Applications *-aws-dev). Créé quand son identité IAM est connue.
module "argocd_access" {
  source = "../../modules/argocd-access"
  count  = length(var.argocd_hub_principal_arns) > 0 ? 1 : 0

  cluster_name       = module.eks.cluster_name
  hub_principal_arns = var.argocd_hub_principal_arns
  tags               = local.tags
}
