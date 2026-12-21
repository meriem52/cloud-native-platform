variable "cluster_name" {
  description = "Cluster EKS sur lequel Argo CD déploie."
  type        = string
}

variable "hub_principal_arns" {
  description = "Rôles IAM des composants Argo CD (application-controller, server) autorisés à assumer le rôle de déploiement."
  type        = list(string)

  validation {
    # Des rôles précis, jamais un compte entier (":root"), un utilisateur à clés ou "*".
    condition = length(var.hub_principal_arns) > 0 && alltrue([
      for arn in var.hub_principal_arns : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/[\\w+=,.@/-]+$", arn))
    ])
    error_message = "hub_principal_arns attend au moins un ARN de rôle IAM (ni compte entier, ni utilisateur, ni \"*\")."
  }
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}
