# Accès d'un Argo CD central au cluster EKS, sans clé ni token statique : l'identité IAM d'Argo CD
# assume ce rôle (awsAuthConfig du Secret de cluster), et une Access Entry EKS lui donne ses droits
# Kubernetes. Le rôle n'a aucune permission AWS : s'authentifier auprès de l'API EKS ne demande
# qu'un appel sts:GetCallerIdentity signé, autorisé à toute identité.

data "aws_partition" "current" {}

data "aws_iam_policy_document" "assume" {
  statement {
    sid = "ArgoCdHub"
    # TagSession : requis quand l'identité d'Argo CD vient d'EKS Pod Identity (tags de session transitifs).
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "AWS"
      identifiers = var.hub_principal_arns
    }
  }
}

resource "aws_iam_role" "deployer" {
  # Nom fixe : la politique IAM d'Argo CD (autre cluster, voire autre compte) doit pouvoir le citer.
  name               = "${var.cluster_name}-argocd-deployer"
  description        = "Déploiement par Argo CD sur le cluster ${var.cluster_name}"
  assume_role_policy = data.aws_iam_policy_document.assume.json
  tags               = var.tags
}

resource "aws_eks_access_entry" "deployer" {
  cluster_name  = var.cluster_name
  principal_arn = aws_iam_role.deployer.arn
  type          = "STANDARD"
  tags          = var.tags
}

# Administrateur du cluster : les add-ons créent des CRD, des webhooks et des ClusterRoles, ce que les
# politiques d'accès EKS plus étroites (Admin, Edit) n'autorisent pas. Le périmètre de chaque
# Application est borné en amont par les AppProjects « platform » et « shopflow ».
resource "aws_eks_access_policy_association" "deployer" {
  cluster_name  = var.cluster_name
  principal_arn = aws_eks_access_entry.deployer.principal_arn
  policy_arn    = "arn:${data.aws_partition.current.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }
}
