mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/shopflow-test-argocd-deployer" }
  }
}

variables {
  cluster_name       = "shopflow-test"
  hub_principal_arns = ["arn:aws:iam::210987654321:role/argocd-hub"]
}

run "only_the_hub_can_assume_the_role" {
  command = plan

  assert {
    condition     = one(data.aws_iam_policy_document.assume.statement[0].principals).identifiers == toset(["arn:aws:iam::210987654321:role/argocd-hub"])
    error_message = "Seuls les rôles d'Argo CD déclarés doivent pouvoir assumer le rôle."
  }

  assert {
    condition     = aws_iam_role.deployer.name == "shopflow-test-argocd-deployer"
    error_message = "Le nom du rôle doit être prévisible pour la politique IAM du hub."
  }
}

run "access_entry_binds_the_role_to_the_cluster" {
  command = apply

  assert {
    condition     = aws_eks_access_entry.deployer.principal_arn == output.role_arn && aws_eks_access_entry.deployer.cluster_name == "shopflow-test"
    error_message = "L'Access Entry doit viser le rôle de déploiement sur ce cluster."
  }

  assert {
    condition     = endswith(aws_eks_access_policy_association.deployer.policy_arn, "/AmazonEKSClusterAdminPolicy") && aws_eks_access_policy_association.deployer.access_scope[0].type == "cluster"
    error_message = "Argo CD installe des CRD et des ClusterRoles : droits d'administration du cluster attendus."
  }
}

run "rejects_whole_account" {
  command = plan
  variables {
    hub_principal_arns = ["arn:aws:iam::210987654321:root"]
  }
  expect_failures = [var.hub_principal_arns]
}

run "rejects_wildcard" {
  command = plan
  variables {
    hub_principal_arns = ["*"]
  }
  expect_failures = [var.hub_principal_arns]
}

run "rejects_empty_list" {
  command = plan
  variables {
    hub_principal_arns = []
  }
  expect_failures = [var.hub_principal_arns]
}
