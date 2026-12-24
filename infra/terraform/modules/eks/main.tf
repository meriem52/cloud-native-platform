data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  partition = data.aws_partition.current.partition
}

# ---- Chiffrement des Secrets Kubernetes (envelope encryption) ----

resource "aws_kms_key" "secrets" {
  #checkov:skip=CKV2_AWS_64:Politique de clé par défaut du compte ; l'accès est délégué à IAM
  description             = "Chiffrement des Secrets du cluster ${var.cluster_name}"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  tags                    = var.tags
}

# ---- Plan de contrôle ----

resource "aws_cloudwatch_log_group" "cluster" {
  #checkov:skip=CKV_AWS_158:Logs du plan de contrôle chiffrés par la clé gérée CloudWatch
  #checkov:skip=CKV_AWS_338:Rétention paramétrable (log_retention_days)
  name              = "/aws/eks/${var.cluster_name}/cluster"
  retention_in_days = var.log_retention_days
  tags              = var.tags
}

data "aws_iam_policy_document" "cluster_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "cluster" {
  name_prefix        = "${var.cluster_name}-cluster-"
  assume_role_policy = data.aws_iam_policy_document.cluster_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_eks_cluster" "this" {
  name                          = var.cluster_name
  version                       = var.kubernetes_version
  role_arn                      = aws_iam_role.cluster.arn
  enabled_cluster_log_types     = ["api", "audit", "authenticator", "controllerManager", "scheduler"]
  bootstrap_self_managed_addons = false

  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = false
  }

  vpc_config {
    subnet_ids              = var.subnet_ids
    endpoint_private_access = true
    endpoint_public_access  = length(var.endpoint_public_access_cidrs) > 0
    public_access_cidrs     = length(var.endpoint_public_access_cidrs) > 0 ? var.endpoint_public_access_cidrs : null
  }

  encryption_config {
    resources = ["secrets"]
    provider {
      key_arn = aws_kms_key.secrets.arn
    }
  }

  upgrade_policy {
    support_type = "STANDARD"
  }

  tags = var.tags

  depends_on = [
    aws_iam_role_policy_attachment.cluster,
    aws_cloudwatch_log_group.cluster,
  ]
}

# ---- Accès : EKS Access Entries (plus de ConfigMap aws-auth) ----

resource "aws_eks_access_entry" "admin" {
  for_each      = toset(var.admin_principal_arns)
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
}

resource "aws_eks_access_policy_association" "admin" {
  for_each      = toset(var.admin_principal_arns)
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  policy_arn    = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.admin]
}

# ---- Node group système (Graviton, AL2023) ----

data "aws_iam_policy_document" "node_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name_prefix        = "${var.cluster_name}-node-"
  assume_role_policy = data.aws_iam_policy_document.node_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "AmazonEKSWorkerNodeMinimalPolicy",
    "AmazonEC2ContainerRegistryPullOnly",
    "AmazonSSMManagedInstanceCore",
  ])
  role       = aws_iam_role.node.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/${each.value}"
}

resource "aws_eks_node_group" "system" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "system"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = var.subnet_ids
  ami_type        = "AL2023_ARM_64_STANDARD"
  capacity_type   = var.system_node_group.capacity_type
  instance_types  = var.system_node_group.instance_types

  scaling_config {
    min_size     = var.system_node_group.min_size
    max_size     = var.system_node_group.max_size
    desired_size = var.system_node_group.desired_size
  }

  update_config {
    max_unavailable_percentage = 33
  }

  labels = {
    "node.shopflow.io/pool" = "system"
  }

  # Seuls les workloads système (et Karpenter) tolèrent ce taint ; les applications vont
  # sur les nœuds provisionnés par Karpenter.
  taint {
    key    = "CriticalAddonsOnly"
    value  = "true"
    effect = "NO_SCHEDULE"
  }

  tags = var.tags

  lifecycle {
    ignore_changes = [scaling_config[0].desired_size]
  }

  # Sans CNI, un nœud reste NotReady et la création du node group échoue : les add-ons réseau d'abord.
  depends_on = [aws_iam_role_policy_attachment.node, aws_eks_addon.this]
}

# ---- Add-ons managés ----

# Droits ENI du VPC CNI portés par son ServiceAccount, et non par les rôles des nœuds
# (AmazonEKSWorkerNodeMinimalPolicy ne les contient pas) : les autres pods n'en héritent pas.
module "vpc_cni_identity" {
  source = "../workload-identity"

  cluster_name        = aws_eks_cluster.this.name
  namespace           = "kube-system"
  service_account     = "aws-node"
  managed_policy_arns = { vpc-cni = "arn:${local.partition}:iam::aws:policy/AmazonEKS_CNI_Policy" }
  tags                = var.tags
}

# DaemonSets installés avant tout nœud (système ou Karpenter).
resource "aws_eks_addon" "this" {
  for_each = toset(["vpc-cni", "kube-proxy", "eks-pod-identity-agent"])

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = each.value
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "PRESERVE"
  # Le VPC CNI n'applique les NetworkPolicies qu'avec son agent eBPF activé (zero trust, ADR 0017).
  configuration_values = each.value == "vpc-cni" ? jsonencode({
    enableNetworkPolicy = "true"
    nodeAgent           = { enablePolicyEventLogs = "true" }
  }) : null
  tags = var.tags

  depends_on = [module.vpc_cni_identity]
}

# Deployment : il lui faut des nœuds pour devenir actif.
resource "aws_eks_addon" "coredns" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "coredns"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "PRESERVE"
  configuration_values = jsonencode({
    tolerations = [{ key = "CriticalAddonsOnly", operator = "Exists" }]
  })
  tags = var.tags

  depends_on = [aws_eks_node_group.system]
}

# Volumes EBS des StatefulSets (ex. NATS JetStream). Les droits EC2 vont au seul contrôleur du driver.
module "ebs_csi_identity" {
  source = "../workload-identity"

  cluster_name        = aws_eks_cluster.this.name
  namespace           = "kube-system"
  service_account     = "ebs-csi-controller-sa"
  managed_policy_arns = { ebs-csi = "arn:${local.partition}:iam::aws:policy/AmazonEBSCSIDriverPolicyV2" }
  tags                = var.tags
}

# Contrôleur (Deployment) sur les nœuds système ; l'agent (DaemonSet) tourne sur tous les nœuds.
# La StorageClass est déclarée en GitOps (deploy/platform/addons/nats/manifests/aws).
resource "aws_eks_addon" "ebs_csi" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "aws-ebs-csi-driver"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "PRESERVE"
  configuration_values = jsonencode({
    controller = {
      # Pod Identity ne fournit que les identifiants et l'IMDS est fermé aux pods : région explicite.
      region       = data.aws_region.current.region
      nodeSelector = { "node.shopflow.io/pool" = "system" }
      tolerations  = [{ key = "CriticalAddonsOnly", operator = "Exists" }]
    }
  })
  tags = var.tags

  depends_on = [aws_eks_node_group.system, module.ebs_csi_identity]
}

moved {
  from = aws_eks_addon.this["coredns"]
  to   = aws_eks_addon.coredns
}

# ---- Karpenter : rôle des nœuds, découverte et file d'interruptions Spot ----
# Le contrôleur, l'EC2NodeClass et le NodePool sont déployés par Argo CD (deploy/platform/addons/karpenter) ;
# son identité AWS vient du module karpenter.

# Nom fixe, sans suffixe aléatoire : l'EC2NodeClass versionné dans Git le référence (spec.role).
resource "aws_iam_role" "karpenter_node" {
  name               = "${var.cluster_name}-karpenter-node"
  assume_role_policy = data.aws_iam_policy_document.node_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "karpenter_node" {
  for_each = toset([
    "AmazonEKSWorkerNodeMinimalPolicy",
    "AmazonEC2ContainerRegistryPullOnly",
    "AmazonSSMManagedInstanceCore",
  ])
  role       = aws_iam_role.karpenter_node.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/${each.value}"
}

resource "aws_eks_access_entry" "karpenter_node" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_iam_role.karpenter_node.arn
  type          = "EC2_LINUX"
}

# Les nœuds Karpenter reçoivent le groupe de sécurité du cluster (même accès à l'API et à RDS que les
# nœuds système), trouvé par ce tag dans securityGroupSelectorTerms de l'EC2NodeClass.
resource "aws_ec2_tag" "karpenter_discovery" {
  resource_id = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
  key         = "karpenter.sh/discovery"
  value       = var.cluster_name
}

resource "aws_sqs_queue" "karpenter_interruption" {
  name                      = "${var.cluster_name}-karpenter"
  message_retention_seconds = 300
  sqs_managed_sse_enabled   = true
  tags                      = var.tags
}

data "aws_iam_policy_document" "karpenter_interruption" {
  statement {
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.karpenter_interruption.arn]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com", "sqs.amazonaws.com"]
    }
  }
}

resource "aws_sqs_queue_policy" "karpenter_interruption" {
  queue_url = aws_sqs_queue.karpenter_interruption.url
  policy    = data.aws_iam_policy_document.karpenter_interruption.json
}

locals {
  karpenter_events = {
    spot_interruption = { source = ["aws.ec2"], detail-type = ["EC2 Spot Instance Interruption Warning"] }
    rebalance         = { source = ["aws.ec2"], detail-type = ["EC2 Instance Rebalance Recommendation"] }
    state_change      = { source = ["aws.ec2"], detail-type = ["EC2 Instance State-change Notification"] }
    health            = { source = ["aws.health"], detail-type = ["AWS Health Event"] }
  }
}

resource "aws_cloudwatch_event_rule" "karpenter" {
  for_each      = local.karpenter_events
  name_prefix   = "${substr(var.cluster_name, 0, 20)}-${replace(each.key, "_", "-")}-"
  event_pattern = jsonencode(each.value)
  tags          = var.tags
}

resource "aws_cloudwatch_event_target" "karpenter" {
  for_each = local.karpenter_events
  rule     = aws_cloudwatch_event_rule.karpenter[each.key].name
  arn      = aws_sqs_queue.karpenter_interruption.arn
}
