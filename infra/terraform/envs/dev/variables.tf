variable "region" {
  description = "Région AWS."
  type        = string
  default     = "eu-west-3"
}

variable "cluster_name" {
  description = "Nom du cluster EKS."
  type        = string
  default     = "shopflow-dev"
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
  description = "Sous-domaine public du cluster, délégué depuis la zone parente. Doit correspondre à domainFilters dans deploy/platform/clusters/aws-dev/external-dns.yaml."
  type        = string
  default     = "dev.shopflow.example.com"
}
