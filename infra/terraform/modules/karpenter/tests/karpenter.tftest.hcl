mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-3" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/shopflow-test-karpenter" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
}

variables {
  cluster_name           = "shopflow-test"
  node_role_arn          = "arn:aws:iam::123456789012:role/shopflow-test-karpenter-node"
  interruption_queue_arn = "arn:aws:sqs:eu-west-3:123456789012:shopflow-test-karpenter"
}

run "binds_controller_service_account" {
  command = apply

  assert {
    condition = (
      module.identity.association.namespace == "kube-system" &&
      module.identity.association.service_account == "karpenter"
    )
    error_message = "Le rôle doit être lié au ServiceAccount kube-system/karpenter du chart."
  }
}

run "resolves_every_upstream_variable" {
  command = plan

  assert {
    condition = alltrue([
      for p in aws_iam_policy.this : !strcontains(p.policy, "$${") && can(jsondecode(p.policy))
    ])
    error_message = "Toutes les variables CloudFormation des politiques amont doivent être remplacées."
  }

  # Limite AWS d'une politique gérée : 6144 caractères, espaces exclus.
  assert {
    condition     = alltrue([for p in aws_iam_policy.this : length(replace(p.policy, "/\\s/", "")) <= 6144])
    error_message = "Une politique gérée ne peut pas dépasser 6144 caractères."
  }

  assert {
    condition     = alltrue([for p in aws_iam_policy.this : strcontains(p.description, "1.15.5")])
    error_message = "Chaque politique doit indiquer la version du contrôleur dont elle provient."
  }
}

run "passes_only_the_node_role" {
  command = plan

  assert {
    condition = [
      for s in jsondecode(aws_iam_policy.this["iam-integration"].policy).Statement : s.Resource
      if contains(flatten([s.Action]), "iam:PassRole")
    ] == ["arn:aws:iam::123456789012:role/shopflow-test-karpenter-node"]
    error_message = "iam:PassRole doit viser le seul rôle des nœuds Karpenter."
  }

  assert {
    condition = [
      for s in jsondecode(aws_iam_policy.this["interruption"].policy).Statement : s.Resource
    ] == ["arn:aws:sqs:eu-west-3:123456789012:shopflow-test-karpenter"]
    error_message = "Le contrôleur ne doit lire que la file d'interruptions du cluster."
  }
}

run "terminates_only_its_own_instances" {
  command = plan

  # Une mise à jour des politiques qui perdrait ces garde-fous échoue ici.
  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_policy.this["node-lifecycle"].policy).Statement :
      s.Condition.StringEquals["aws:ResourceTag/kubernetes.io/cluster/shopflow-test"] == "owned"
      if contains(flatten([s.Action]), "ec2:TerminateInstances")
    ])
    error_message = "Karpenter ne doit supprimer que les instances portant le tag du cluster."
  }

  assert {
    condition = alltrue(flatten([
      for p in aws_iam_policy.this : [
        for s in jsondecode(p.policy).Statement : [for a in flatten([s.Action]) : a != "*" && !endswith(a, ":*")]
      ]
    ]))
    error_message = "Les politiques de référence ne doivent contenir aucune action générique."
  }
}

run "adapts_policies_to_partition" {
  command = plan

  override_data {
    target = data.aws_partition.current
    values = { partition = "aws-cn" }
  }

  assert {
    condition     = !strcontains(aws_iam_policy.this["node-lifecycle"].policy, "arn:aws:") && strcontains(aws_iam_policy.this["node-lifecycle"].policy, "arn:aws-cn:ec2:eu-west-3")
    error_message = "Les ARN des politiques doivent suivre la partition et la région du compte."
  }
}

run "rejects_wildcard_node_role" {
  command = plan

  variables {
    node_role_arn = "arn:aws:iam::123456789012:role/*"
  }

  expect_failures = [var.node_role_arn]
}
