mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-3" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:eu-west-3:123456789012:key/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
  mock_resource "aws_sqs_queue" {
    defaults = {
      arn = "arn:aws:sqs:eu-west-3:123456789012:shopflow-test-karpenter"
      url = "https://sqs.eu-west-3.amazonaws.com/123456789012/shopflow-test-karpenter"
    }
  }
}

variables {
  cluster_name         = "shopflow-test"
  subnet_ids           = ["subnet-a", "subnet-b", "subnet-c"]
  admin_principal_arns = ["arn:aws:iam::123456789012:role/platform-admins"]
}

run "private_api_and_encrypted_secrets" {
  command = plan

  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].endpoint_public_access == false && aws_eks_cluster.this.vpc_config[0].endpoint_private_access == true
    error_message = "L'API doit être privée par défaut."
  }

  assert {
    condition     = contains(aws_eks_cluster.this.encryption_config[0].resources, "secrets")
    error_message = "Les Secrets Kubernetes doivent être chiffrés par KMS."
  }

  assert {
    condition     = length(aws_eks_cluster.this.enabled_cluster_log_types) == 5
    error_message = "Tous les logs du plan de contrôle (dont audit) doivent être activés."
  }
}

run "access_entries_replace_aws_auth" {
  command = plan

  assert {
    condition     = aws_eks_cluster.this.access_config[0].authentication_mode == "API" && aws_eks_cluster.this.access_config[0].bootstrap_cluster_creator_admin_permissions == false
    error_message = "Authentification par Access Entries uniquement, sans admin implicite du créateur."
  }

  assert {
    condition     = length(aws_eks_access_policy_association.admin) == 1
    error_message = "Chaque administrateur déclaré reçoit une Access Policy."
  }
}

run "public_endpoint_restricted_to_cidrs" {
  command = plan

  variables {
    endpoint_public_access_cidrs = ["203.0.113.0/24"]
  }

  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].endpoint_public_access == true && aws_eks_cluster.this.vpc_config[0].public_access_cidrs == toset(["203.0.113.0/24"])
    error_message = "L'endpoint public doit être limité aux CIDR fournis."
  }
}

run "system_nodes_are_tainted_graviton" {
  command = plan

  assert {
    condition     = aws_eks_node_group.system.ami_type == "AL2023_ARM_64_STANDARD"
    error_message = "Nœuds système Graviton sous AL2023 attendus."
  }

  assert {
    condition     = one(aws_eks_node_group.system.taint).key == "CriticalAddonsOnly"
    error_message = "Les nœuds système doivent être réservés aux add-ons."
  }

  assert {
    condition     = contains(keys(aws_eks_addon.this), "eks-pod-identity-agent")
    error_message = "L'agent EKS Pod Identity est requis."
  }
}

run "network_addons_come_with_their_own_identity" {
  command = plan

  assert {
    condition     = contains(keys(aws_eks_addon.this), "vpc-cni") && !contains(keys(aws_eks_addon.this), "coredns")
    error_message = "Le CNI s'installe avant les nœuds ; CoreDNS, qui a besoin de nœuds, après."
  }

  assert {
    condition     = jsondecode(aws_eks_addon.this["vpc-cni"].configuration_values).enableNetworkPolicy == "true"
    error_message = "Le VPC CNI doit appliquer les NetworkPolicies."
  }

  assert {
    condition     = module.vpc_cni_identity.association.namespace == "kube-system" && module.vpc_cni_identity.association.service_account == "aws-node"
    error_message = "Le VPC CNI doit recevoir ses droits ENI par Pod Identity."
  }

  assert {
    condition = alltrue([
      for a in concat(values(aws_iam_role_policy_attachment.node), values(aws_iam_role_policy_attachment.karpenter_node)) :
      !endswith(a.policy_arn, "AmazonEKS_CNI_Policy")
    ])
    error_message = "Les rôles des nœuds ne doivent pas porter les droits ENI."
  }
}

run "ebs_volumes_are_available_to_stateful_workloads" {
  command = plan

  assert {
    condition     = module.ebs_csi_identity.association.namespace == "kube-system" && module.ebs_csi_identity.association.service_account == "ebs-csi-controller-sa"
    error_message = "Le contrôleur EBS CSI doit recevoir ses droits EC2 par Pod Identity."
  }

  assert {
    condition     = jsondecode(aws_eks_addon.ebs_csi.configuration_values).controller.region == "eu-west-3"
    error_message = "La région doit être explicite : l'IMDS est inaccessible depuis les pods."
  }

  assert {
    condition = (
      jsondecode(aws_eks_addon.ebs_csi.configuration_values).controller.nodeSelector["node.shopflow.io/pool"] == "system" &&
      one(jsondecode(aws_eks_addon.ebs_csi.configuration_values).controller.tolerations).key == "CriticalAddonsOnly"
    )
    error_message = "Le contrôleur EBS CSI doit tourner sur les nœuds système."
  }

  assert {
    condition = alltrue([
      for a in concat(values(aws_iam_role_policy_attachment.node), values(aws_iam_role_policy_attachment.karpenter_node)) :
      !strcontains(a.policy_arn, "EBSCSI")
    ])
    error_message = "Les rôles des nœuds ne doivent pas porter les droits EBS."
  }
}

run "karpenter_nodes_are_discoverable_from_git" {
  command = plan

  assert {
    condition     = aws_iam_role.karpenter_node.name == "shopflow-test-karpenter-node"
    error_message = "Le rôle des nœuds Karpenter doit avoir un nom fixe, référencé par l'EC2NodeClass."
  }

  assert {
    condition     = aws_ec2_tag.karpenter_discovery.key == "karpenter.sh/discovery" && aws_ec2_tag.karpenter_discovery.value == "shopflow-test"
    error_message = "Le groupe de sécurité du cluster doit porter le tag de découverte de Karpenter."
  }
}

run "karpenter_interruption_handling" {
  command = plan

  assert {
    condition     = length(aws_cloudwatch_event_rule.karpenter) == 4 && aws_sqs_queue.karpenter_interruption.sqs_managed_sse_enabled
    error_message = "Les 4 règles EventBridge et une file SQS chiffrée sont attendues."
  }
}

run "rejects_single_system_node" {
  command = plan

  variables {
    system_node_group = {
      instance_types = ["m7g.large"]
      min_size       = 1
      max_size       = 2
      desired_size   = 1
    }
  }

  expect_failures = [var.system_node_group]
}
