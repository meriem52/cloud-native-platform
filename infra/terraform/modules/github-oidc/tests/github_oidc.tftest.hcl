mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_iam_openid_connect_provider" {
    defaults = { arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
}

variables {
  repository        = "meriem52/cloud-native-platform"
  state_bucket_arn  = "arn:aws:s3:::shopflow-tfstate"
  state_kms_key_arn = "arn:aws:kms:eu-west-3:123456789012:key/abc"
}

run "plan_role_trusts_only_this_repository" {
  command = apply

  assert {
    condition = alltrue([
      for c in data.aws_iam_policy_document.plan_assume.statement[0].condition :
      c.variable != "token.actions.githubusercontent.com:sub" || alltrue([for v in c.values : startswith(v, "repo:meriem52/cloud-native-platform:")])
    ])
    error_message = "Le rôle de plan ne doit faire confiance qu'au dépôt déclaré."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.plan_readonly.policy_arn == "arn:aws:iam::aws:policy/ReadOnlyAccess"
    error_message = "Le rôle de plan doit être en lecture seule."
  }
}

run "apply_role_requires_protected_environment" {
  command = apply

  assert {
    condition = contains(flatten([
      for c in data.aws_iam_policy_document.apply_assume.statement[0].condition : c.values
    ]), "repo:meriem52/cloud-native-platform:environment:aws-dev")
    error_message = "Le rôle d'apply doit exiger l'environnement GitHub protégé."
  }
}

run "reuses_existing_oidc_provider" {
  command = plan

  variables {
    create_oidc_provider = false
  }

  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 0
    error_message = "Aucun fournisseur OIDC ne doit être créé s'il existe déjà."
  }
}

run "rejects_invalid_repository" {
  command = plan

  variables {
    repository = "not a repo"
  }

  expect_failures = [var.repository]
}
