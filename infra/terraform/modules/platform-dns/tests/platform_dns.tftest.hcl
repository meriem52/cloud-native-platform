mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_route53_zone" {
    defaults = {
      arn     = "arn:aws:route53:::hostedzone/Z0123456789ABCDEFGHIJ"
      zone_id = "Z0123456789ABCDEFGHIJ"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
}

variables {
  cluster_name = "shopflow-test"
  domain_name  = "test.shopflow.example.com"
}

run "binds_addon_service_accounts" {
  command = plan

  assert {
    condition = (
      module.external_dns_identity.association.namespace == "external-dns" &&
      module.external_dns_identity.association.service_account == "external-dns"
    )
    error_message = "external-dns doit être lié au ServiceAccount external-dns/external-dns du chart."
  }

  assert {
    condition = (
      module.cert_manager_identity.association.namespace == "cert-manager" &&
      module.cert_manager_identity.association.service_account == "cert-manager"
    )
    error_message = "cert-manager doit être lié au ServiceAccount cert-manager/cert-manager du chart."
  }

  assert {
    condition     = aws_route53_zone.this.name == "test.shopflow.example.com" && !aws_route53_zone.this.force_destroy
    error_message = "Zone du cluster incorrecte ou supprimable avec ses enregistrements par défaut."
  }
}

run "dns01_permissions_are_scoped_to_txt_challenges" {
  command = apply

  assert {
    condition = alltrue([
      for s in module.cert_manager_identity.statements : s.sid != "SolveDns01Challenges" || (
        length(s.resources) == 1 && contains(s.resources, "arn:aws:route53:::hostedzone/Z0123456789ABCDEFGHIJ") &&
        anytrue([for c in s.conditions : c.variable == "route53:ChangeResourceRecordSetsRecordTypes" && length(c.values) == 1 && contains(c.values, "TXT")]) &&
        anytrue([for c in s.conditions : c.variable == "route53:ChangeResourceRecordSetsNormalizedRecordNames" && length(c.values) == 1 && contains(c.values, "_acme-challenge.*")])
      )
    ])
    error_message = "cert-manager ne doit modifier que des TXT _acme-challenge de la zone du cluster."
  }

  assert {
    condition = alltrue(flatten([
      for s in concat(module.external_dns_identity.statements, module.cert_manager_identity.statements) : [
        for r in s.resources : r != "*" || alltrue([for a in s.actions : startswith(a, "route53:ListHostedZones")])
      ]
    ]))
    error_message = "Seules les actions de liste des zones peuvent viser \"*\"."
  }
}

run "rejects_invalid_domain" {
  command = plan

  variables {
    domain_name = "Dev.Shopflow.Example.com."
  }

  expect_failures = [var.domain_name]
}
