# Runbook — budget d'erreur de latence (`<Service>LatencyBudgetBurn`)

SLI : part des requêtes servies en plus de **250 ms**
(`http_server_request_duration_seconds_bucket{le="0.25"}` comparé au total). Objectif : 99 % des requêtes
sous 250 ms sur 30 jours, pour chaque service. Sévérités et fenêtres : comme le
[runbook de disponibilité](slo-availability.md).

## 1. Mesurer

Tableau **ShopFlow — services (RED et SLO)**, panneau *Duration* : p50, p95 et p99 par service. Les points
(exemplars) du p95 ouvrent directement une trace lente dans Tempo.

- p50 stable, p99 en hausse : quelques requêtes lentes (verrou, requête SQL, appel externe).
- Toutes les percentiles en hausse : saturation (CPU limité, file d'attente, nœud surchargé).

## 2. Trouver la cause

1. **Trace lente** : TraceQL `{ resource.service.name = "catalog" && duration > 250ms }`. Le tail sampling
   conserve toutes les traces de plus de 300 ms.
2. **Saturation du pod** : `kubectl top pods -n shopflow-<env>`, throttling CPU
   (`rate(container_cpu_cfs_throttled_periods_total[5m])`) dans Prometheus.
3. **Saturation du nœud** : tableau **ShopFlow — nœuds (USE)** (CPU, mémoire, disque, réseau).
4. **Base de données** : temps des spans `db` dans la trace ; sur AWS, Performance Insights de l'instance RDS.
5. **Saga asynchrone** (orders, inventory) : retard de consommation NATS, voir le
   [runbook NATS](nats.md) (`nats consumer info`).

## 3. Atténuer

- Saturation : relever `resources.limits` ou `autoscaling.maxReplicas` dans les valeurs du service, puis
  promotion GitOps.
- Régression d'une version : retour arrière comme pour la disponibilité.
- Requête SQL lente : index manquant → migration dans `services/<service>/migrations/`.
