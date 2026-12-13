variable "name" {
  description = "Nom du réseau (préfixe des ressources)."
  type        = string
}

variable "cidr_block" {
  description = "Plage CIDR du VPC."
  type        = string
  default     = "10.20.0.0/16"

  validation {
    condition     = can(cidrhost(var.cidr_block, 0)) && tonumber(split("/", var.cidr_block)[1]) <= 20
    error_message = "cidr_block doit être un CIDR IPv4 valide de taille /20 ou plus grande."
  }
}

variable "azs" {
  description = "Zones de disponibilité utilisées (2 ou 3)."
  type        = list(string)

  validation {
    condition     = length(var.azs) >= 2 && length(var.azs) <= 3
    error_message = "Utiliser 2 ou 3 zones de disponibilité."
  }
}

variable "single_nat_gateway" {
  description = "Une seule NAT gateway (dev, économique) ou une par zone (prod, haute disponibilité)."
  type        = bool
  default     = false
}

variable "cluster_name" {
  description = "Nom du cluster EKS, pour les tags de découverte des sous-réseaux par les load balancers et Karpenter."
  type        = string
}

variable "interface_endpoints" {
  description = "Services AWS joignables en privé via des VPC endpoints d'interface."
  type        = list(string)
  default     = ["ecr.api", "ecr.dkr", "sts", "logs", "secretsmanager"]
}

variable "flow_logs_retention_days" {
  description = "Rétention des VPC flow logs dans CloudWatch."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}

variable "flow_logs_kms_key_arn" {
  description = "Clé KMS de chiffrement des flow logs (recommandé en production)."
  type        = string
  default     = null
}
