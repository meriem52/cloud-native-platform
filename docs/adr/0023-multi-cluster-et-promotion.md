# ADR 0023 — Multi-cluster : staging sur son propre cluster et promotion dev → staging → prod

- Statut : accepté
- Date : 2026-12-24

## Contexte

Une image passait de dev à prod en une seule promotion. Dev est jetable (Spot, NAT unique, RDS mono-zone,
données de test) : un comportement propre à la prod (Multi-AZ, trois serveurs NATS par zone, canary,
quotas) n'était observé qu'en prod.

## Décision

- **Cluster `aws-staging`** : racine Terraform `infra/terraform/envs/staging`, même assemblage de modules
  que dev mais dimensionné comme la prod (NAT par zone, RDS Multi-AZ avec protection contre la
  suppression, nœuds système à la demande), état séparé (`shopflow/staging`). Les secrets de la CI
  restent dans dev.
- **Enregistrement Argo CD** : `deploy/argocd/clusters/aws-staging.yaml` (profil `aws`, `shopflow.io/env:
  staging`) ; l'ApplicationSet `shopflow-services` accepte désormais `dev`, `staging` et `prod`, en
  synchro automatique partout sauf en prod. Les add-ons suivent le profil, les valeurs propres au cluster
  sont dans `deploy/platform/clusters/aws-staging`.
- **Valeurs `values-staging.yaml`** : configuration de la prod à échelle réduite (HPA 2 à 6, PDB, canary
  analysé, KEDA, External Secrets sur `shopflow-staging-orders/connection`).
- **Chemin de promotion imposé** par `tools/promote` : `copy` n'accepte que dev → staging et
  staging → prod (testé) ; le workflow `Promotion` propose la cible et ouvre une PR soumise à revue.

## Conséquences

- Coût : un second cluster EKS et une seconde RDS Multi-AZ ; staging peut être arrêté hors campagnes
  de recette (Terraform `destroy` hors base, protégée).
- Les deux racines Terraform restent explicites plutôt qu'un module « environnement » : la différence de
  dimensionnement se lit dans le diff entre `envs/dev` et `envs/staging`.
- En CI, staging est rendu et validé comme dev (add-ons du profil `aws`), sans déploiement réel.
