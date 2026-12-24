variable "region" {
  description = "Région AWS du backend d'état."
  type        = string
  default     = "eu-west-3"
}

variable "name_prefix" {
  description = "Préfixe des ressources."
  type        = string
  default     = "shopflow"
}

variable "github_repository" {
  description = "Dépôt GitHub autorisé à assumer les rôles CI (owner/name)."
  type        = string
  default     = "meriem52/cloud-native-platform"
}

variable "cost_allocation_tags" {
  description = "Tags utilisateur activés pour la répartition des coûts (posés par default_tags dans envs/*)."
  type        = list(string)
  default     = ["project", "environment", "team", "cost-center"]
}
