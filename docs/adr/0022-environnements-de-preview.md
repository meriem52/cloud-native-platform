# ADR 0022 — Environnements de preview par pull request

- Statut : accepté
- Date : 2026-12-24

## Contexte

Une PR n'était vérifiée que par la CI (tests, kind, compose) : impossible de montrer une fonctionnalité en
cours de revue sur une stack complète, ni de tester une migration avec les autres services sans fusionner.

## Décision

- **ApplicationSet `shopflow-previews`** : générateur `pullRequest` (GitHub, label `preview`) croisé avec les
  composants ; une Application par (PR × composant), à la révision de tête de la PR, dans le namespace
  `shopflow-pr-<n>`, projet Argo CD `previews` limité à `shopflow-pr-*` sur le cluster d'Argo CD.
- **Socle** (chart `deploy/previews/chart`) : namespace (Pod Security `restricted`, chaos désactivé),
  `ResourceQuota`, `LimitRange`, NetworkPolicy d'isolation (entrées depuis le namespace, le Gateway et la
  supervision), PostgreSQL et NATS éphémères. Le socle porte le namespace : retirer le label ou fermer la PR
  supprime les Applications, et le prune supprime tout.
- **Images** : `preview-images.yml` publie `pr-<n>-<sha7>` pour les PR du dépôt portant le label ; les PR de
  forks ne déclenchent rien (pas de jeton d'écriture, label posé par un mainteneur).
- Services : valeurs dev du dépôt, sans External Secrets, KEDA, canary ni HPA ; route
  `pr-<n>.preview.<domaine>`, smoke test PostSync.

## Conséquences

- Les previews échappent aux politiques Kyverno des namespaces de services (images non signées, données
  dans le namespace) : elles ne tournent que sur le cluster de dev et n'ont aucun accès aux secrets AWS.
- Le générateur interroge l'API GitHub toutes les 3 minutes avec le jeton `argocd/github-token`.
- Les étiquettes `pr-*` s'accumulent sur GHCR : une politique de rétention du registre est à prévoir.
