# Bases PostgreSQL en libre-service

Décision : [ADR 0025](../adr/0025-bases-en-libre-service-crossplane.md).

## Demander une base

Ajouter dans le dépôt, par PR, une ressource dans le namespace du service :

```yaml
apiVersion: platform.shopflow.io/v1alpha1
kind: PostgreSQLInstance
metadata:
  name: reporting-db
  namespace: shopflow-dev
  labels:
    shopflow.io/team: commerce
spec:
  size: small          # small (db.t4g.micro), medium (db.t4g.medium), large (db.r7g.large)
  storageGB: 20        # extensible automatiquement jusqu'à 4 fois
  highAvailability: false
  databaseName: reporting
```

Après la synchro Argo CD, Crossplane crée l'instance RDS (10 à 15 minutes) et le Secret
`reporting-db-connection` (`address`, `port`, `username`, `password`) dans le même namespace, à référencer
depuis les valeurs du service (`secretEnv`).

## Suivre et supprimer

```bash
kubectl -n shopflow-dev get postgresqlinstances
kubectl -n shopflow-dev describe postgresqlinstance reporting-db   # conditions Synced / Ready
```

La protection contre la suppression est active : retirer la ressource du dépôt ne supprime pas la base
sans intervention de l'équipe plateforme, et un instantané final est toujours pris.

## Côté plateforme

Après chaque `terraform apply` qui touche au réseau d'un cluster :

```bash
scripts/crossplane-environment.sh aws-dev   # régénère l'EnvironmentConfig shopflow-rds, à committer
```
