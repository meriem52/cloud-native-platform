variable "cluster_name" {
  description = "Cluster EKS dont les add-ons reçoivent les rôles Pod Identity."
  type        = string
}

variable "domain_name" {
  description = "Sous-domaine public dédié au cluster (ex. dev.shopflow.example.com), sans point final."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.domain_name))
    error_message = "domain_name doit être un FQDN en minuscules, sans point final."
  }
}

variable "force_destroy" {
  description = "Supprimer la zone même si elle contient encore des enregistrements (environnements jetables)."
  type        = bool
  default     = false
}

variable "external_dns" {
  description = "ServiceAccount d'external-dns (valeurs par défaut du chart, release « external-dns »)."
  type = object({
    namespace       = optional(string, "external-dns")
    service_account = optional(string, "external-dns")
  })
  default = {}
}

variable "cert_manager" {
  description = "ServiceAccount du contrôleur cert-manager (valeurs par défaut du chart, release « cert-manager »)."
  type = object({
    namespace       = optional(string, "cert-manager")
    service_account = optional(string, "cert-manager")
  })
  default = {}
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}
