# Identité AWS de l'AWS Load Balancer Controller (add-on deploy/platform/addons/aws-load-balancer-controller) :
# il crée les NLB des Services LoadBalancer (dont celui du Gateway Envoy) et leurs target groups.
# La politique est celle publiée par le projet amont pour la version du contrôleur
# (docs/install/iam_policy.json), recopiée sans modification dans iam-policy.json : on la remplace à
# chaque montée de version du chart, on ne la réécrit pas. Les actions de création et de modification
# y sont conditionnées aux tags elbv2.k8s.aws/cluster posés par le contrôleur.

data "aws_partition" "current" {}

locals {
  # Le fichier amont vise la partition commerciale ; on l'adapte à la partition courante.
  policy_json = replace(file("${path.module}/iam-policy.json"), "arn:aws:", "arn:${data.aws_partition.current.partition}:")
}

resource "aws_iam_policy" "this" {
  #checkov:skip=CKV_AWS_355:Politique de référence amont : les actions Describe* d'EC2/ELB n'acceptent pas de restriction par ressource
  #checkov:skip=CKV_AWS_290:Politique de référence amont : les écritures sont conditionnées aux tags elbv2.k8s.aws/cluster du contrôleur
  #checkov:skip=CKV_AWS_289:Politique de référence amont : shield/WAF sur les ALB, ec2:AuthorizeSecurityGroupIngress sur les groupes du contrôleur
  name_prefix = substr("${var.cluster_name}-aws-load-balancer-controller-", 0, 102)
  description = "AWS Load Balancer Controller ${var.controller_version} (politique de référence amont) pour ${var.cluster_name}"
  policy      = local.policy_json
  tags        = var.tags
}

module "identity" {
  source = "../workload-identity"

  cluster_name        = var.cluster_name
  namespace           = var.namespace
  service_account     = var.service_account
  managed_policy_arns = { aws-load-balancer-controller = aws_iam_policy.this.arn }
  tags                = var.tags
}
