# Runbook — Canary annulé ou analyse en erreur (Argo Rollouts)

Alertes : `ShopflowCanaryAborted`, `ShopflowAnalysisRunError`. Contexte : [ADR 0018](../adr/0018-livraison-progressive-argo-rollouts.md).

## Qualifier

```bash
kubectl -n shopflow-prod get rollout <service> -o wide
kubectl -n shopflow-prod get analysisrun -l rollouts-pod-template-hash --sort-by=.metadata.creationTimestamp
kubectl -n shopflow-prod get analysisrun <run> -o jsonpath='{range .status.metricResults[*]}{.name}{"\t"}{.phase}{"\t"}{.measurements[-1:].value}{"\n"}{end}'
```

- **`Degraded` après `Failed`** : l'analyse a vu la version canary sous les seuils (succès < 99 % ou p95 >
  250 ms). La version stable sert déjà 100 % du trafic : aucune action urgente, l'incident est la
  régression elle-même. Comparer dans Grafana (tableau *ShopFlow — services RED*) le pod canary et les
  pods stables ; les traces Tempo du pod canary donnent la route fautive.
- **`Error`** : la mesure n'a pas pu être faite (Prometheus injoignable, requête invalide). Vérifier
  `kps-prometheus` et la requête rendue dans l'`AnalysisTemplate` `<service>-canary`.

## Corriger et relancer

- Corriger dans Git (revert ou correctif) : la synchro suivante crée une nouvelle révision et relance le
  canary depuis le début.
- Faux positif avéré (pic de trafic sans lien, dépendance en panne) : relancer la même révision.

```bash
kubectl argo rollouts retry rollout <service> -n shopflow-prod
```

- Urgence absolue (correctif critique, analyse impossible) : promouvoir sans analyse, en le consignant
  dans le ticket d'incident.

```bash
kubectl argo rollouts promote <service> -n shopflow-prod --full
```

## À ne pas faire

- Modifier le Deployment `<service>` à la main : il est réduit à zéro par le Rollout et piloté par Git.
- Désactiver l'analyse pour « faire passer » une version : c'est la seule barrière automatique en prod.
