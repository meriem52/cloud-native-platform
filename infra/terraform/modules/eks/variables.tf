variable "cluster_name" {
  description = "Nom du cluster EKS."
  type        = string
}

variable "kubernetes_version" {
  description = "Version de Kubernetes."
  type        = string
  default     = "1.33"
}

variable "subnet_ids" {
  description = "Sous-réseaux privés pour le plan de contrôle et les nœuds."
  type        = list(string)
}

variable "endpoint_public_access_cidrs" {
  description = "CIDR autorisés sur l'endpoint public de l'API. Liste vide : endpoint privé uniquement."
  type        = list(string)
  default     = []
}

variable "system_node_group" {
  description = "Node group managé pour les composants système (Karpenter, CoreDNS, add-ons)."
  type = object({
    instance_types = list(string)
    min_size       = number
    max_size       = number
    desired_size   = number
    capacity_type  = optional(string, "ON_DEMAND")
  })
  default = {
    instance_types = ["m7g.large"]
    min_size       = 2
    max_size       = 4
    desired_size   = 2
  }

  validation {
    condition     = var.system_node_group.min_size >= 2 && var.system_node_group.min_size <= var.system_node_group.desired_size && var.system_node_group.desired_size <= var.system_node_group.max_size
    error_message = "Il faut au moins 2 nœuds système et min <= desired <= max."
  }
}

variable "admin_principal_arns" {
  description = "Rôles IAM administrateurs du cluster (EKS Access Entries)."
  type        = list(string)
  default     = []
}

variable "log_retention_days" {
  description = "Rétention des logs du plan de contrôle."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}
