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
  description = <<-EOT
    Permissions IAM minimales du workload. Les actions génériques ("*" seul ou "service:*") sont refusées.
    La ressource "*" n'est admise que pour les actions de la liste blanche (actions de lecture qu'AWS ne
    permet pas de restreindre à une ressource, ex. route53:ListHostedZones), seules dans leur statement.
    conditions : conditions IAM optionnelles (ex. types d'enregistrements DNS autorisés).
  EOT
  type = list(object({
    sid       = string
    actions   = list(string)
    resources = list(string)
    conditions = optional(list(object({
      test     = string
      variable = string
      values   = list(string)
    })), [])
  }))

  validation {
    condition = alltrue([
      for s in var.policy_statements : alltrue([for a in s.actions : a != "*" && !endswith(a, ":*")])
    ])
    error_message = "Moindre privilège : les actions \"*\" et \"service:*\" sont interdites."
  }

  validation {
    # Liste blanche : actions sans support des permissions au niveau ressource
    # (https://docs.aws.amazon.com/service-authorization/latest/reference/list_amazonroute53.html).
    condition = alltrue([
      for s in var.policy_statements : !contains(s.resources, "*") || (
        length(s.resources) == 1 &&
        alltrue([for a in s.actions : contains(["route53:ListHostedZones", "route53:ListHostedZonesByName"], a)])
      )
    ])
    error_message = "Moindre privilège : chaque statement doit cibler des ressources explicites (\"*\" réservé aux actions de liste Route53 non restreignables, seules dans leur statement)."
  }
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}
