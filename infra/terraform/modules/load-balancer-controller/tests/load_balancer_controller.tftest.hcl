mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/shopflow-test-aws-load-balancer-controller" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
}

variables {
  cluster_name = "shopflow-test"
}

run "binds_controller_service_account" {
  command = apply

  assert {
    condition = (
      module.identity.association.namespace == "kube-system" &&
      module.identity.association.service_account == "aws-load-balancer-controller"
    )
    error_message = "Le rôle doit être lié au ServiceAccount kube-system/aws-load-balancer-controller du chart."
  }

  assert {
    condition     = output.policy_arn == "arn:aws:iam::123456789012:policy/shopflow-test-aws-load-balancer-controller"
    error_message = "La politique de référence doit être attachée au rôle du contrôleur."
  }
}

run "reference_policy_scopes_writes_to_controller_tags" {
  command = plan

  # Toute action de création ou de suppression d'ELB / de groupe de sécurité doit être conditionnée aux
  # tags du contrôleur : une mise à jour de iam-policy.json qui perdrait ces garde-fous échoue ici.
  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_policy.this.policy).Statement : (
        length(setintersection(
          toset(flatten([s.Action])),
          toset(["elasticloadbalancing:DeleteLoadBalancer", "elasticloadbalancing:DeleteTargetGroup", "ec2:DeleteSecurityGroup", "elasticloadbalancing:CreateLoadBalancer"])
        )) == 0 || can(s.Condition.Null)
      )
    ])
    error_message = "Les créations et suppressions d'ELB et de groupes de sécurité doivent être conditionnées aux tags elbv2.k8s.aws/cluster."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_policy.this.policy).Statement : alltrue([for a in flatten([s.Action]) : a != "*" && !endswith(a, ":*")])
    ])
    error_message = "La politique de référence ne doit contenir aucune action générique."
  }

  assert {
    condition     = strcontains(aws_iam_policy.this.description, "v3.8.0")
    error_message = "La politique doit indiquer la version du contrôleur dont elle provient."
  }
}

run "adapts_policy_to_partition" {
  command = plan

  override_data {
    target = data.aws_partition.current
    values = { partition = "aws-cn" }
  }

  assert {
    condition     = !strcontains(aws_iam_policy.this.policy, "arn:aws:") && strcontains(aws_iam_policy.this.policy, "arn:aws-cn:elasticloadbalancing")
    error_message = "Les ARN de la politique doivent suivre la partition du compte."
  }
}
