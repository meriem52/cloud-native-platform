# ADR 0021 — Sauvegarde et reprise avec Velero (RPO et RTO)

- Statut : accepté
- Date : 2026-12-24

## Contexte

Argo CD reconstruit les objets déclarés dans Git, mais pas l'état : volumes JetStream, `JENKINS_HOME`,
ressources créées hors Git (secrets projetés, historiques). La base `orders` est sur RDS, avec ses propres
sauvegardes automatiques (rétention 7 jours en dev, restauration à un instant donné).

## Décision

**Velero** (add-on `velero`, chart 12.2.6, profil aws) avec le plugin AWS v1.14.5.

- Stockage : bucket S3 dédié (module Terraform `backup`) chiffré par une clé KMS à rotation annuelle,
  versionné, sans accès public, transport TLS imposé, expiration à 35 jours. Volumes : instantanés EBS.
- Identité : Pod Identity du ServiceAccount `velero/velero`, droits limités au bucket, à sa clé et aux
  instantanés (les `Describe*` d'EBS, non restreignables, sont seuls admis sur `*`).
- Planifications et objectifs :

| Planification | Périmètre | Fréquence | Rétention | RPO |
| --- | --- | --- | --- | --- |
| `shopflow-data-hourly` | `shopflow-data` (JetStream) | toutes les heures | 48 h | 1 h |
| `shopflow-daily` | namespaces ShopFlow et `argocd` | 01:30 UTC | 30 jours | 24 h |
| `jenkins-home` | `jenkins` (PVC `JENKINS_HOME`) | 02:00 UTC | 14 jours | 24 h |
| RDS (hors Velero) | base `orders` | continue | 7 jours (dev) | 5 min |

- **RTO visé : 1 h** pour un cluster reconstruit (Terraform, Argo CD, restauration Velero des données),
  15 min pour la restauration d'un namespace. Exercice mensuel dans un namespace jetable.
- Alertes : échec de sauvegarde, dernière sauvegarde réussie plus ancienne que deux périodes.

## Conséquences

- Pas de copie inter-région en dev : une perte de région n'est pas couverte (réplication S3 et copie
  d'instantanés à ajouter pour la prod).
- Procédures : [velero.md](../runbooks/velero.md).
