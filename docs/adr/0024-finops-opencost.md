# ADR 0024 — FinOps : OpenCost, labels de coûts et tableau de bord par équipe

- Statut : accepté
- Date : 2026-12-24

## Contexte

Le coût de la plateforme n'était visible qu'en facture AWS globale : impossible de dire ce que coûte un
service, une équipe ou un environnement, ni de repérer la capacité payée mais inutilisée.

## Décision

- **Labels de coûts** posés par le chart sur toutes les ressources et les pods : `shopflow.io/team`
  (`cost.team` de chaque service) et `shopflow.io/cost-center`. Côté AWS, tags `team` et `cost-center`
  par `default_tags` dans chaque racine Terraform, activés comme tags de répartition des coûts par le
  bootstrap (`aws_ce_cost_allocation_tag`).
- **OpenCost** (add-on `opencost`, chart 2.5.37) sur tous les profils : il lit Prometheus et y réexpose
  le coût horaire des nœuds et l'allocation des conteneurs ; tarifs publics AWS sur EKS. Identifiant de
  cluster par `defaultClusterId` (agrégation multi-cluster).
- **kube-state-metrics** expose les labels de coûts des pods (`metricLabelsAllowlist`).
- **Tableau de bord « ShopFlow — coûts »** (généré par `tools/observability/dashboards.py`) : coût mensuel
  du cluster et de ShopFlow, capacité inutilisée, coût par équipe, par service et par namespace,
  efficacité CPU (utilisé / réservé), coût non attribué (pods sans équipe).

## Conséquences

- Les coûts Kubernetes sont des estimations d'allocation (requests ou usage), pas la facture : la
  réconciliation se fait dans Cost Explorer grâce aux mêmes clés de tags.
- Un pod sans `shopflow.io/team` apparaît dans « coût non attribué » : c'est l'indicateur de la dette de
  marquage.
