# ADR 0001 — Monorepo et choix de la stack

- Statut : accepté
- Date : 2026-12-13

## Contexte

Le projet doit démontrer une chaîne DevOps complète (code, CI/CD, infrastructure, GitOps, observabilité,
sécurité) et rester lisible pour un relecteur qui découvre le dépôt. Il évolue par petits incréments
quotidiens et doit rester cohérent d'un jour à l'autre.

## Décision

1. **Monorepo** : services, charts Helm, manifests GitOps, Terraform et documentation vivent dans un seul
   dépôt. La CI détecte les chemins modifiés pour ne construire que ce qui change.
2. **Cloud cible : AWS (EKS)**, avec un environnement local équivalent sur `kind` pour que tout soit
   testable sans compte cloud.
3. **Langages** : Go pour les services à forte charge (`gateway`, `catalog`, `orders`), Python FastAPI pour
   `inventory`, afin de montrer une CI polyglotte.
4. **Terraform** (et non Pulumi/CDK) pour l'IaC : standard du marché, écosystème de linters et de scanners
   de politiques mature.
5. **Argo CD** pour le GitOps (UI, ApplicationSets, Argo Rollouts dans le même écosystème).
6. **OpenTelemetry** comme unique couche d'instrumentation, avec la stack Grafana (Prometheus, Loki, Tempo)
   en backend.
7. **Kyverno** pour la policy-as-code dans le cluster (politiques en YAML, vérification native des
   signatures Cosign) et **OPA/conftest** pour les politiques sur Terraform.

## Conséquences

- Un seul endroit pour comprendre et faire évoluer la plateforme ; la CI doit être sélective pour rester
  rapide.
- Les dépendances cloud sont isolées dans `infra/terraform` : la plateforme peut aussi tourner sur `kind`.
- Chaque nouveau choix structurant fait l'objet d'un ADR numéroté dans ce dossier.
