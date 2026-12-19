# DNS public d'un cluster et identités AWS des add-ons qui le pilotent :
# - zone Route53 dédiée (sous-domaine délégué depuis la zone parente) ;
# - external-dns : publie les enregistrements des HTTPRoute / Services dans cette zone uniquement ;
# - cert-manager : résout les défis ACME DNS-01 (Let's Encrypt), limité aux TXT _acme-challenge.
# Les rôles sont liés aux ServiceAccounts des charts par EKS Pod Identity (module workload-identity).

data "aws_partition" "current" {}

resource "aws_route53_zone" "this" {
  #checkov:skip=CKV2_AWS_38:DNSSEC demande une clé KMS en us-east-1 et un enregistrement DS dans la zone parente, gérée hors de ce dépôt
  #checkov:skip=CKV2_AWS_39:Journalisation des requêtes DNS (CloudWatch us-east-1) non requise pour une zone de service sans donnée sensible
  name          = var.domain_name
  comment       = "ShopFlow ${var.cluster_name} : enregistrements gérés par external-dns et cert-manager"
  force_destroy = var.force_destroy
  tags          = var.tags
}

locals {
  zone_arn   = aws_route53_zone.this.arn
  change_arn = "arn:${data.aws_partition.current.partition}:route53:::change/*"
}

module "external_dns_identity" {
  source = "../workload-identity"

  cluster_name    = var.cluster_name
  namespace       = var.external_dns.namespace
  service_account = var.external_dns.service_account
  policy_statements = [
    {
      sid       = "ManageRecordsInClusterZone"
      actions   = ["route53:ChangeResourceRecordSets", "route53:ListResourceRecordSets", "route53:ListTagsForResources"]
      resources = [local.zone_arn]
    },
    {
      # Découverte des zones : AWS ne permet pas de restreindre cette action à une ressource.
      # domainFilters (valeurs du cluster) limite external-dns à la zone ci-dessus.
      sid       = "DiscoverHostedZones"
      actions   = ["route53:ListHostedZones"]
      resources = ["*"]
    },
  ]
  tags = var.tags
}

module "cert_manager_identity" {
  source = "../workload-identity"

  cluster_name    = var.cluster_name
  namespace       = var.cert_manager.namespace
  service_account = var.cert_manager.service_account
  policy_statements = [
    {
      sid       = "SolveDns01Challenges"
      actions   = ["route53:ChangeResourceRecordSets"]
      resources = [local.zone_arn]
      # Uniquement des TXT _acme-challenge : cert-manager ne peut pas détourner d'autres noms.
      conditions = [
        {
          test     = "ForAllValues:StringEquals"
          variable = "route53:ChangeResourceRecordSetsRecordTypes"
          values   = ["TXT"]
        },
        {
          test     = "ForAllValues:StringLike"
          variable = "route53:ChangeResourceRecordSetsNormalizedRecordNames"
          values   = ["_acme-challenge.*"]
        },
        {
          test     = "ForAllValues:StringEquals"
          variable = "route53:ChangeResourceRecordSetsActions"
          values   = ["UPSERT", "DELETE"]
        },
      ]
    },
    {
      sid       = "ReadClusterZone"
      actions   = ["route53:ListResourceRecordSets"]
      resources = [local.zone_arn]
    },
    {
      sid       = "WaitForPropagation"
      actions   = ["route53:GetChange"]
      resources = [local.change_arn]
    },
    {
      sid       = "FindHostedZone"
      actions   = ["route53:ListHostedZonesByName"]
      resources = ["*"]
    },
  ]
  tags = var.tags
}
