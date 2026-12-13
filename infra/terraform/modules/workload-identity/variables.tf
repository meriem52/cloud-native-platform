variable "cluster_name" {
  description = "Cluster EKS."
  type        = string
}

variable "namespace" {
  description = "Namespace Kubernetes du ServiceAccount."
  type        = string
}

variable "service_account" {
  description = "Nom du ServiceAccount Kubernetes."
  type        = string
}

variable "policy_statements" {
  description = "Permissions IAM minimales du workload. Les actions génériques (\"*\" seul ou \"service:*\") sont refusées."
  type = list(object({
    sid       = string
    actions   = list(string)
    resources = list(string)
  }))

  validation {
    condition = alltrue([
      for s in var.policy_statements : alltrue([for a in s.actions : a != "*" && !endswith(a, ":*")])
    ])
    error_message = "Moindre privilège : les actions \"*\" et \"service:*\" sont interdites."
  }

  validation {
    condition     = alltrue([for s in var.policy_statements : !contains(s.resources, "*")])
    error_message = "Moindre privilège : chaque statement doit cibler des ressources explicites."
  }
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}
