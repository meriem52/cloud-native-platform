# ADR 0018 — Livraison progressive : canary Argo Rollouts piloté par Prometheus

- Statut : accepté
- Date : 2026-12-24

## Contexte

En prod, une nouvelle version remplaçait l'ancienne par un `RollingUpdate` : dès que les sondes passaient,
tout le trafic basculait, et une régression visible seulement sous trafic réel (taux de 5xx, latence)
n'était détectée que par les alertes SLO, après avoir consommé du budget d'erreur. Le retour arrière
demandait une action humaine (revert Git, synchro Argo CD).

## Décision

**Argo Rollouts** (add-on `argo-rollouts`, chart 2.44.2, contrôleur v1.11) sur tous les profils.

- Le chart des services rend, si `rollout.enabled`, un `Rollout` qui **référence le Deployment existant**
  (`workloadRef`, `scaleDown: progressively`) au lieu de le remplacer : le gabarit de pod reste unique, les
  tests et politiques du Deployment restent valables, et la migration se fait sans coupure (le Deployment
  ne perd ses réplicas qu'au rythme du Rollout). HPA et ScaledObject visent alors le Rollout.
- Stratégie canary par **poids de réplicas** : 20 %, 2 min, 50 %, 3 min, 80 %, 2 min, puis 100 %.
- **Analyse en arrière-plan** (`AnalysisTemplate` rendu par le chart) dès la première étape, sur les seules
  réplicas canary (`k8s_pod_name` = `<rollout>-<hash>-…`, hash fourni par `podTemplateHashValue: Latest`) :
  taux de succès HTTP ≥ 99 % et latence p95 ≤ 250 ms, mêmes métriques OTel et seuils que les SLO
  ([ADR 0014](0014-pipeline-observabilite.md)). Deux mesures en échec annulent le canary : le Rollout revient
  seul à la version stable et passe `Degraded` (alerte `ShopflowCanaryAborted`).
- Activé en **prod** pour les quatre services ; dev garde un Deployment simple (boucle rapide).
- Sur kind, `scripts/delivery-e2e.sh` vérifie la reprise d'un Deployment, sa réduction à zéro, puis un
  canary complet avec `AnalysisRun` réussie.

## Alternatives écartées

- **Répartition fine par Gateway API** (plugin Argo Rollouts pour Envoy Gateway) : poids exacts au pour-cent,
  mais un plugin de plus à charger dans le contrôleur et à maintenir ; le poids par réplicas suffit avec trois
  réplicas minimum en prod. Réévaluable si le trafic justifie des canaries à 1 %.
- **Flagger** : équivalent fonctionnel, mais Argo Rollouts s'intègre à la santé Argo CD déjà utilisée.
- **Blue/green** : double la capacité pendant le déploiement et bascule tout d'un coup.

## Conséquences

- Sans trafic sur les réplicas canary, l'analyse ne conclut pas à l'échec (résultat vide ou NaN accepté) :
  un service sans trafic est promu sur la seule base des sondes.
- Le canary par réplicas impose `maxSurge` : un pod de plus pendant le déploiement, à prévoir dans le quota.
- Runbook : [canary.md](../runbooks/canary.md).
