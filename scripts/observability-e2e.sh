#!/usr/bin/env bash
# Vérifie de bout en bout la chaîne de télémétrie installée par les add-ons (CI kind) :
# telemetrygen → otel-agent → otel-gateway → Tempo / Prometheus / Loki, puis Grafana provisionné.
set -euo pipefail

NS=observability
TG_IMAGE="${TG_IMAGE:-ghcr.io/open-telemetry/opentelemetry-collector-contrib/telemetrygen:v0.167.0}"
AGENT="otel-agent.${NS}.svc.cluster.local:4317"
SERVICE="telemetrygen-e2e"
PIDS=()
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; }
trap cleanup EXIT

forward() { # forward <service> <port local>:<port distant>
  kubectl -n "$NS" port-forward "svc/$1" "$2" >/dev/null 2>&1 &
  PIDS+=("$!")
}
retry() { # retry <description> <commande…> : jusqu'à 3 minutes
  local what="$1"; shift
  for _ in $(seq 1 36); do
    if "$@"; then echo "ok: ${what}"; return 0; fi
    sleep 5
  done
  echo "::error::${what} : aucune donnée après 3 minutes" >&2
  return 1
}

kubectl -n "$NS" rollout status daemonset/otel-agent-agent --timeout=3m
kubectl -n "$NS" rollout status deployment/otel-gateway --timeout=3m

# Spans en erreur : toujours conservées par le tail sampling du gateway.
for signal in traces metrics logs; do
  extra=()
  case "$signal" in
    traces) extra=(--traces 20 --status-code Error) ;;
    metrics) extra=(--metrics 20) ;;
    logs) extra=(--logs 20 --body "shopflow e2e log") ;;
  esac
  kubectl -n "$NS" run "tg-${signal}" --image="$TG_IMAGE" --restart=Never --quiet -- \
    "$signal" --otlp-endpoint "$AGENT" --otlp-insecure --service "$SERVICE" --rate 5 "${extra[@]}"
done
for signal in traces metrics logs; do
  kubectl -n "$NS" wait "pod/tg-${signal}" --for=jsonpath='{.status.phase}'=Succeeded --timeout=3m
done

forward tempo 3200:3200
forward kps-prometheus 9090:9090
forward loki 3100:3100
forward kps-grafana 3000:80
sleep 3

tempo_has_trace() {
  curl -fsS "http://127.0.0.1:3200/api/search?tags=service.name%3D${SERVICE}&limit=5" \
    | jq -e '.traces | length > 0' >/dev/null
}
prometheus_has_metrics() {
  # job = service.namespace/service.name ; k8s_attributes déduit service.namespace du namespace du pod.
  curl -fsS --get "http://127.0.0.1:9090/api/v1/query" --data-urlencode "query=count({job=~\".*${SERVICE}\"})" \
    | jq -e '.data.result | length > 0' >/dev/null
}
loki_has_logs() {
  curl -fsS --get "http://127.0.0.1:3100/loki/api/v1/query_range" \
    --data-urlencode "query={service_name=\"${SERVICE}\"}" --data-urlencode "limit=5" \
    | jq -e '.data.result | length > 0' >/dev/null
}
retry "Tempo reçoit les traces" tempo_has_trace
retry "Prometheus reçoit les métriques OTLP" prometheus_has_metrics || {
  curl -fsS "http://127.0.0.1:9090/api/v1/label/job/values"; echo; exit 1
}
retry "Loki reçoit les logs OTLP" loki_has_logs || {
  curl -fsS "http://127.0.0.1:3100/loki/api/v1/label/service_name/values"; echo; exit 1
}

# Règles SLO chargées par Prometheus, tableaux de bord provisionnés dans Grafana.
slo_rules_loaded() {
  curl -fsS "http://127.0.0.1:9090/api/v1/rules?type=record" \
    | jq -e '[.data.groups[].name | select(startswith("sloth-slo-sli-recordings-gateway"))] | length > 0' >/dev/null
}
retry "règles SLO chargées par Prometheus" slo_rules_loaded
password="$(kubectl -n "$NS" get secret kps-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
dashboards_provisioned() {
  curl -fsS -u "admin:${password}" "http://127.0.0.1:3000/api/search?tag=shopflow" \
    | jq -e '[.[].uid] | contains(["shopflow-red", "shopflow-use"])' >/dev/null
}
retry "tableaux de bord ShopFlow dans Grafana" dashboards_provisioned
datasources_ok() {
  for uid in prometheus tempo loki; do
    curl -fsS -u "admin:${password}" "http://127.0.0.1:3000/api/datasources/uid/${uid}/health" \
      | jq -e '.status == "OK"' >/dev/null || return 1
  done
}
retry "sources Prometheus, Tempo et Loki joignables depuis Grafana" datasources_ok
