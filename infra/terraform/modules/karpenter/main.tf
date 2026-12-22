# Identité AWS du contrôleur Karpenter (add-on deploy/platform/addons/karpenter) : il lance et supprime
# les instances EC2 des nœuds applicatifs, et lit la file des interruptions Spot.
# Les politiques sont celles publiées par le projet amont pour la version du contrôleur (CloudFormation
# getting-started-with-karpenter), recopiées sans modification dans policies/ avec leurs variables
# ${AWS::...}, remplacées ci-dessous : à chaque montée de version du chart on les remplace, on ne les
# réécrit pas. Seule la politique ZonalShift est omise (settings.enableZonalShift désactivé).
# Le rôle des nœuds, la file SQS et les règles EventBridge sont créés par le module eks.

data "aws_partition" "current" {}
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  policy_names = toset(["node-lifecycle", "iam-integration", "eks-integration", "interruption", "resource-discovery"])

  # Variables CloudFormation remplacées en deux temps : contexte AWS, puis ressources du cluster.
  # Un test vérifie qu'il n'en reste aucune.
  policy_context = {
    for name in local.policy_names : name => replace(replace(replace(
      file("${path.module}/policies/${name}.json"),
      "$${AWS::Partition}", data.aws_partition.current.partition),
      "$${AWS::Region}", data.aws_region.current.region),
    "$${AWS::AccountId}", data.aws_caller_identity.current.account_id)
  }
  policy_json = {
    for name, policy in local.policy_context : name => replace(replace(replace(
      policy,
      "$${ClusterName}", var.cluster_name),
      "$${KarpenterNodeRole.Arn}", var.node_role_arn),
    "$${KarpenterInterruptionQueue.Arn}", var.interruption_queue_arn)
  }
}

resource "aws_iam_policy" "this" {
  #checkov:skip=CKV_AWS_355:Politique de référence amont : les actions Describe*, pricing et ListInstanceProfiles n'acceptent pas de restriction par ressource
  #checkov:skip=CKV_AWS_290:Politique de référence amont : les écritures sont conditionnées aux tags kubernetes.io/cluster/<cluster> et karpenter.sh/nodepool
  #checkov:skip=CKV_AWS_289:Politique de référence amont : iam:PassRole limité au rôle des nœuds, profils d'instance conditionnés aux tags du cluster
  for_each = local.policy_names

  name_prefix = substr("${var.cluster_name}-karpenter-${each.key}-", 0, 102)
  description = "Karpenter ${var.controller_version} (politique de référence amont ${each.key}) pour ${var.cluster_name}"
  policy      = local.policy_json[each.key]
  tags        = var.tags
}

module "identity" {
  source = "../workload-identity"

  cluster_name        = var.cluster_name
  namespace           = var.namespace
  service_account     = var.service_account
  managed_policy_arns = { for name in local.policy_names : name => aws_iam_policy.this[name].arn }
  tags                = var.tags
}
