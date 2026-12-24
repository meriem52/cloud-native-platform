variable "name" {
  description = "Préfixe des ressources (ex. shopflow-dev) ; le bucket s'appelle <name>-velero par défaut."
  type        = string
}

variable "bucket_name" {
  description = "Nom du bucket, si <name>-velero est déjà pris (les noms S3 sont globaux) ; à reporter dans deploy/platform/clusters/<cluster>/velero.yaml."
  type        = string
  default     = null
}

variable "cluster_name" {
  description = "Cluster EKS dont Velero sauvegarde l'état et les volumes."
  type        = string
}

variable "retention_days" {
  description = "Durée de conservation des objets de sauvegarde ; au moins la plus longue TTL Velero (30 jours)."
  type        = number
  default     = 35

  validation {
    condition     = var.retention_days >= 30
    error_message = "La rétention S3 doit couvrir la TTL des sauvegardes quotidiennes (30 jours)."
  }
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}
