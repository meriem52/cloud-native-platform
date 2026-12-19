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
