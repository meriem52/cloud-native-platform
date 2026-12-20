variable "cluster_name" {
  description = "Cluster EKS dont le contrôleur reçoit le rôle Pod Identity."
  type        = string
}

variable "controller_version" {
  description = "Version du contrôleur dont iam-policy.json est la politique de référence (appVersion du chart épinglé dans addon.aws.yaml)."
  type        = string
  default     = "v3.8.0"

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.controller_version))
    error_message = "controller_version doit être une version épinglée (vX.Y.Z)."
  }
}

variable "namespace" {
  description = "Namespace du contrôleur (namespace de l'add-on)."
  type        = string
  default     = "kube-system"
}

variable "service_account" {
  description = "ServiceAccount du contrôleur (serviceAccount.name des valeurs de l'add-on)."
  type        = string
  default     = "aws-load-balancer-controller"
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}
