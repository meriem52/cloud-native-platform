variable "cluster_name" {
  description = "Cluster EKS dont le contrôleur reçoit le rôle Pod Identity."
  type        = string
}

variable "controller_version" {
  description = "Version du contrôleur dont policies/ contient les politiques de référence (version du chart épinglé dans addon.aws.yaml)."
  type        = string
  default     = "1.15.5"

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.controller_version))
    error_message = "controller_version doit être une version épinglée (X.Y.Z)."
  }
}

variable "node_role_arn" {
  description = "Rôle IAM des nœuds lancés par Karpenter : le seul que le contrôleur peut transmettre à EC2 (iam:PassRole)."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/[^*]+$", var.node_role_arn))
    error_message = "node_role_arn doit être l'ARN d'un rôle IAM précis."
  }
}

variable "interruption_queue_arn" {
  description = "ARN de la file SQS des interruptions Spot (module eks)."
  type        = string
}

variable "namespace" {
  description = "Namespace du contrôleur (namespace de l'add-on)."
  type        = string
  default     = "kube-system"
}

variable "service_account" {
  description = "ServiceAccount du contrôleur (serviceAccount.name des valeurs de l'add-on)."
  type        = string
  default     = "karpenter"
}

variable "tags" {
  description = "Tags additionnels."
  type        = map(string)
  default     = {}
}
