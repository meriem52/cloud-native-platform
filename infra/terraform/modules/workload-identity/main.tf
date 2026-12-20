# Identité AWS d'un workload Kubernetes via EKS Pod Identity : le ServiceAccount
# <namespace>/<service_account> reçoit un rôle IAM dédié, sans clé ni annotation OIDC.
# Permissions : statements au moindre privilège (validés) et, pour un add-on dont l'éditeur publie
# sa politique IAM de référence, politiques gérées attachées (managed_policy_arns).

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
    # Le rôle n'est assumable que depuis ce cluster.
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/eks-cluster-name"
      values   = [var.cluster_name]
    }
  }
}

resource "aws_iam_role" "this" {
  name_prefix        = substr("${var.cluster_name}-${var.namespace}-${var.service_account}-", 0, 38)
  assume_role_policy = data.aws_iam_policy_document.assume.json
  tags               = merge(var.tags, { "kubernetes.io/service-account" = "${var.namespace}/${var.service_account}" })
}

data "aws_iam_policy_document" "permissions" {
  dynamic "statement" {
    for_each = var.policy_statements
    content {
      sid       = statement.value.sid
      actions   = statement.value.actions
      resources = statement.value.resources

      dynamic "condition" {
        for_each = statement.value.conditions
        content {
          test     = condition.value.test
          variable = condition.value.variable
          values   = condition.value.values
        }
      }
    }
  }
}

resource "aws_iam_role_policy" "this" {
  count = length(var.policy_statements) > 0 ? 1 : 0

  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.permissions.json
}

# Clés statiques : les ARN peuvent n'être connus qu'à l'apply (politique créée par l'appelant).
resource "aws_iam_role_policy_attachment" "managed" {
  for_each = var.managed_policy_arns

  role       = aws_iam_role.this.name
  policy_arn = each.value
}

resource "aws_eks_pod_identity_association" "this" {
  cluster_name    = var.cluster_name
  namespace       = var.namespace
  service_account = var.service_account
  role_arn        = aws_iam_role.this.arn
  tags            = var.tags
}
