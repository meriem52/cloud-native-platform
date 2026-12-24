variable "name" {
  description = "Identifiant de l'instance (ex. shopflow-dev-orders)."
  type        = string
}

variable "vpc_id" {
  description = "VPC de la base."
  type        = string
}

variable "subnet_ids" {
  description = "Sous-réseaux de données (sans route Internet)."
  type        = list(string)
}

variable "allowed_security_group_ids" {
  description = "Groupes de sécurité autorisés à joindre PostgreSQL (ex. nœuds EKS)."
  type        = list(string)
}

variable "engine_version" {
  description = "Version majeure de PostgreSQL."
  type        = string
  default     = "17"
}

variable "instance_class" {
  description = "Classe d'instance (Graviton)."
  type        = string
  default     = "db.t4g.medium"
}

variable "allocated_storage" {
  description = "Stockage initial (Gio) ; l'autoscaling va jusqu'à max_allocated_storage."
  type        = number
  default     = 20
}

variable "max_allocated_storage" {
  description = "Plafond de l'autoscaling du stockage (Gio)."
  type        = number
  default     = 200
}

variable "multi_az" {
  description = "Instance de secours synchrone dans une autre zone."
  type        = bool
  default     = true
}

variable "backup_retention_days" {
  description = "Rétention des sauvegardes automatiques."
  type        = number
  default     = 14

  validation {
    condition     = var.backup_retention_days >= 7
    error_message = "Au moins 7 jours de sauvegardes sont exigés."
  }
}

variable "deletion_protection" {
  description = "Protection contre la suppression."
  type        = bool
  default     = true
}

variable "database_name" {
  description = "Base créée à l'initialisation."
  type        = string
  default     = "orders"
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}

variable "password_version" {
  description = "Version du mot de passe administrateur : l'incrémenter déclenche sa rotation."
  type        = number
  default     = 1
}
