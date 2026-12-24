variable "name" {
  description = "Préfixe des ressources (ex. shopflow-dev) : groupe de sous-réseaux <name>-crossplane."
  type        = string
}

variable "cluster_name" {
  description = "Cluster EKS où tourne le fournisseur Crossplane AWS RDS."
  type        = string
}

variable "vpc_id" {
  description = "VPC des bases."
  type        = string
}

variable "subnet_ids" {
  description = "Sous-réseaux de données (privés, sans route Internet) des bases en libre-service."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "RDS exige des sous-réseaux dans au moins deux zones."
  }
}

variable "allowed_security_group_ids" {
  description = "Groupes de sécurité autorisés à joindre les bases sur 5432 (nœuds du cluster)."
  type        = list(string)
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}
