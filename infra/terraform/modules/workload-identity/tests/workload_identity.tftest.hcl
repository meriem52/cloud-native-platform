mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
}

variables {
  cluster_name    = "shopflow-test"
  namespace       = "shopflow"
  service_account = "orders"
  policy_statements = [{
    sid       = "ReadDatabaseSecret"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:aws:secretsmanager:eu-west-3:123456789012:secret:rds!db-abc"]
  }]
}

run "binds_service_account_to_role" {
  command = plan

  assert {
    condition     = aws_eks_pod_identity_association.this.namespace == "shopflow" && aws_eks_pod_identity_association.this.service_account == "orders"
    error_message = "Association Pod Identity incorrecte."
  }

  assert {
    condition     = aws_iam_role.this.tags["kubernetes.io/service-account"] == "shopflow/orders"
    error_message = "Le rôle doit être étiqueté avec son ServiceAccount."
  }
}

run "rejects_wildcard_actions" {
  command = plan

  variables {
    policy_statements = [{ sid = "TooBroad", actions = ["s3:*"], resources = ["arn:aws:s3:::bucket/*"] }]
  }

  expect_failures = [var.policy_statements]
}

run "rejects_wildcard_resources" {
  command = plan

  variables {
    policy_statements = [{ sid = "TooBroad", actions = ["s3:GetObject"], resources = ["*"] }]
  }

  expect_failures = [var.policy_statements]
}

run "allows_unscoped_route53_listing_only_alone" {
  command = plan

  variables {
    policy_statements = [
      { sid = "ListZones", actions = ["route53:ListHostedZones"], resources = ["*"] },
      {
        sid       = "ChangeTxtRecords"
        actions   = ["route53:ChangeResourceRecordSets"]
        resources = ["arn:aws:route53:::hostedzone/Z0123456789"]
        conditions = [{
          test     = "ForAllValues:StringEquals"
          variable = "route53:ChangeResourceRecordSetsRecordTypes"
          values   = ["TXT"]
        }]
      },
    ]
  }

  assert {
    condition     = aws_eks_pod_identity_association.this.service_account == "orders"
    error_message = "Les actions de liste Route53 sur \"*\" et les conditions doivent être acceptées."
  }
}

run "rejects_unscoped_resources_mixed_with_scopable_actions" {
  command = plan

  variables {
    policy_statements = [{
      sid       = "Mixed"
      actions   = ["route53:ListHostedZones", "route53:ChangeResourceRecordSets"]
      resources = ["*"]
    }]
  }

  expect_failures = [var.policy_statements]
}

run "attaches_vendor_managed_policies" {
  command = plan

  variables {
    policy_statements   = []
    managed_policy_arns = { vendor = "arn:aws:iam::123456789012:policy/vendor-reference" }
  }

  assert {
    condition     = length(aws_iam_role_policy.this) == 0 && aws_iam_role_policy_attachment.managed["vendor"].policy_arn == "arn:aws:iam::123456789012:policy/vendor-reference"
    error_message = "Sans statement, seule la politique gérée doit être attachée (pas de politique inline vide)."
  }
}

run "rejects_role_without_permissions" {
  command = plan

  variables {
    policy_statements = []
  }

  expect_failures = [var.managed_policy_arns]
}

run "rejects_non_policy_arns" {
  command = plan

  variables {
    managed_policy_arns = { vendor = "arn:aws:iam::123456789012:role/not-a-policy" }
  }

  expect_failures = [var.managed_policy_arns]
}
