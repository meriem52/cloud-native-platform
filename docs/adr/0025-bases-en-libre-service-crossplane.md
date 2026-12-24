# ADR 0025 — Bases PostgreSQL en libre-service avec Crossplane

- Statut : accepté
- Date : 2026-12-24

## Contexte

Une nouvelle base demandait une modification Terraform par l'équipe plateforme. Les équipes produit
connaissent Kubernetes et Git, pas les modules RDS ; la plateforme veut garder la main sur le moteur, le
chiffrement, le réseau et les sauvegardes.

## Décision

- **Crossplane v2** (add-on `crossplane`, chart 2.5.0, profil aws) : ressources composites namespacées,
  sans claims. API maison `PostgreSQLInstance` (`platform.shopflow.io/v1alpha1`) : `size` (small, medium,
  large), `storageGB`, `highAvailability`, `databaseName`, rien d'autre.
- **Composition** `postgresqlinstances-aws-rds` (pipeline de fonctions) : RDS PostgreSQL 17 chiffrée,
  privée, gp3 extensible jusqu'à 4 fois, 7 jours de sauvegardes, protection contre la suppression,
  instantané final, mot de passe généré, authentification IAM possible, tag `managed-by=crossplane` et
  tag `team` repris du label de la ressource. Le Secret `<nom>-connection` est écrit dans le namespace
  de l'équipe.
- **Réseau imposé** : groupe de sous-réseaux de données et groupe de sécurité (5432 depuis le cluster
  seulement) créés par le module Terraform `crossplane-rds`, transmis à la composition par
  l'EnvironmentConfig `shopflow-rds` du cluster, généré par `scripts/crossplane-environment.sh`.
- **Moindre privilège** : le fournisseur `provider-aws-rds` (seule famille activée) a une identité Pod
  Identity qui ne crée que des instances étiquetées `managed-by=crossplane` et ne gère que celles-là.

## Conséquences

- Une base de service se demande par PR (`deploy/crossplane/examples/reporting-db.yaml`) et se revoit
  comme du code ; le golden path peut l'ajouter.
- La base `orders`, antérieure, reste gérée par Terraform (module `data`) : pas de migration d'état.
- Sur kind, la CI vérifie l'API (XRD publiée, schéma appliqué) ; la création RDS n'est pas testée sans
  compte AWS.
