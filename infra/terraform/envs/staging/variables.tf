variable "region" {
  description = "Région AWS."
  type        = string
  default     = "eu-west-3"
}

variable "cluster_name" {
  description = "Nom du cluster EKS."
  type        = string
  default     = "shopflow-staging"
}

variable "azs" {
  description = "Zones de disponibilité, figées pour que le réseau ne change pas si AWS en ajoute."
  type        = list(string)
  default     = ["eu-west-3a", "eu-west-3b", "eu-west-3c"]
}

variable "admin_principal_arns" {
  description = "Rôles IAM administrateurs du cluster."
  type        = list(string)
  default     = []
}

variable "domain_name" {
  description = "Sous-domaine public du cluster, délégué depuis la zone parente. Doit correspondre à domainFilters dans deploy/platform/clusters/aws-staging/external-dns.yaml."
  type        = string
  default     = "staging.shopflow.example.com"
}

variable "argocd_hub_principal_arns" {
  description = "Rôles IAM de l'Argo CD central autorisés à déployer sur ce cluster. Vide : aucun accès n'est créé."
  type        = list(string)
  default     = []
}

variable "api_public_access_cidrs" {
  description = "CIDR autorisés sur l'endpoint public de l'API EKS. Vide : API privée uniquement."
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.api_public_access_cidrs, "0.0.0.0/0")
    error_message = "L'API du cluster ne doit pas être ouverte à tout Internet."
  }
}
