variable "repository" {
  description = "Dépôt GitHub autorisé (owner/name)."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.repository))
    error_message = "Format attendu : owner/name."
  }
}

variable "create_oidc_provider" {
  description = "Crée le fournisseur OIDC GitHub (un seul par compte AWS)."
  type        = bool
  default     = true
}

variable "state_bucket_arn" {
  description = "Bucket d'état Terraform."
  type        = string
}

variable "state_kms_key_arn" {
  description = "Clé KMS de l'état Terraform."
  type        = string
}

variable "apply_environment" {
  description = "Environnement GitHub (avec règles de protection) autorisé à assumer le rôle d'apply."
  type        = string
  default     = "aws-dev"
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}
