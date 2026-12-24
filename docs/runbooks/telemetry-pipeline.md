# Runbook — chaîne de télémétrie (`OtelCollectorDown`, `OtelCollectorExportFailures`, `ShopflowMetricsMissing`)

Chemin : services → `otel-agent` (DaemonSet, un par nœud) → `otel-gateway` (2 réplicas, tail sampling) →
Tempo (traces), Prometheus (métriques OTLP), Loki (logs). Décisions : [ADR 0014](../adr/0014-pipeline-observabilite.md).

**Attention** : tant que cette chaîne est coupée, les alertes SLO ne peuvent pas se déclencher.

## État

```bash
kubectl -n observability get pods -o wide
kubectl -n observability logs deploy/otel-gateway --tail=100
kubectl -n observability logs ds/otel-agent-agent --tail=50
```

Métriques internes des collectors (Prometheus) :

```promql
sum by (job, exporter) (rate(otelcol_exporter_send_failed_spans_total[5m]))
sum by (job, exporter) (otelcol_exporter_queue_size)        # file d'attente qui grossit = backend lent
sum by (job, receiver) (rate(otelcol_receiver_refused_spans_total[5m]))  # memory_limiter actif
```

## `OtelCollectorDown`

- Pod `CrashLoopBackOff` après un changement de valeurs : la configuration est invalide. Elle est validée en CI
  (`otelcol-contrib validate`) : comparer avec la dernière synchro Argo CD de `otel-agent` / `otel-gateway`.
- `OOMKilled` : relever `resources.limits.memory` ; le `memory_limiter` est réglé à 80 % de la limite.

## `OtelCollectorExportFailures`

Lire l'exporteur en erreur dans l'étiquette `exporter` :

| Exporteur | Backend | Vérifier |
| --- | --- | --- |
| `otlp_grpc/tempo` | Tempo | `kubectl -n observability get pods -l app.kubernetes.io/name=tempo`, volume plein |
| `otlp_http/prometheus` | Prometheus `/api/v1/otlp` | Prometheus démarré avec `--web.enable-otlp-receiver`, volume plein |
| `otlp_http/loki` | Loki `/otlp` | limites d'ingestion (`429` dans les logs du gateway) |
| `loadbalancing` | otel-gateway | Service headless `otel-gateway-headless` résolu, pods prêts |

## `ShopflowMetricsMissing`

1. Les services exportent-ils ? Variable `OTEL_EXPORTER_OTLP_ENDPOINT` présente
   (`kubectl -n shopflow-<env> get deploy orders -o yaml | grep OTEL`), `telemetry.enabled: true` dans les valeurs.
2. La NetworkPolicy du service autorise-t-elle la sortie vers `observability:4318` ? (générée par le chart quand
   `telemetry.enabled` est vrai).
3. Les métriques arrivent-elles sous un autre `job` ? `count by (job) ({__name__=~"http_server.*"})`.
