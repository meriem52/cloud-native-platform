#!/usr/bin/env bash
# Teste l'add-on NATS du profil aws sur un cluster à trois zones, avec les vrais services :
# rendu appliqué tel quel (seul le provisioner de la StorageClass change), commande créée puis confirmée
# par la saga, NetworkPolicy, perte brutale du leader du stream, redémarrage complet sans perte de message.
# Le contexte kubectl doit viser un cluster jetable (deploy/kind/cluster-3-zones.yaml) où les images
# shopflow-orders:e2e et shopflow-inventory:e2e sont chargées.
# Usage : ./scripts/nats-e2e.sh <rendu nats.yaml de platform-render.sh>
set -euo pipefail

[[ $# -eq 1 && -f "$1" ]] || { echo "usage: $0 <rendered-nats.yaml>" >&2; exit 2; }
context="$(kubectl config current-context)"
[[ "$context" == kind-* ]] || { echo "error: refusing to run on '${context}', expected a kind cluster" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NATS_BOX="${NATS_BOX:-natsio/nats-box:0.20.2}"
NATS_URL="nats://nats.shopflow-data.svc.cluster.local:4222"
tmp="$(mktemp -d)"
forwards=()
cleanup() {
  [[ ${#forwards[@]} -eq 0 ]] || kill "${forwards[@]}" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT

log()  { printf '\033[36m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[32m  ok\033[0m %s\n' "$*"; }
fail() { printf '\033[31mFAIL\033[0m %s\n' "$*" >&2; exit 1; }

retry() { # <essais> <commande...> : une seconde entre deux essais
  local n="$1"; shift
  for _ in $(seq 1 "$n"); do "$@" && return 0; sleep 1; done
  return 1
}

box() { # <pod> <commande...>
  local pod="$1"; shift
  kubectl -n shopflow-dev exec "$pod" -- "$@"
}
stream() { box nats-client nats --server "$NATS_URL" stream info ORDERS --json 2>/dev/null; }
messages() { stream | jq '.state.messages'; }
stream_replicated() { # trois copies à jour : un leader et deux suiveurs synchronisés
  stream | jq -e '.config.num_replicas == 3 and (.cluster.leader // "") != ""
    and ([.cluster.replicas[]? | select(.current and (.offline | not))] | length) == 2' >/dev/null
}

confirmed() { # <id de commande>
  [[ "$(curl -fsS "http://127.0.0.1:18082/v1/orders/$1" | jq -r .status)" == CONFIRMED ]]
}
create_order() {
  curl -fsS -H 'Content-Type: application/json' http://127.0.0.1:18082/v1/orders \
    -d '{"customer_id":"e2e","currency":"EUR","items":[{"sku":"SKU-1003","quantity":1,"unit_price_cents":100}]}' \
    | jq -r .id
}
order_is_confirmed() { # <description>
  local id
  id="$(create_order)"
  retry 90 confirmed "$id" || fail "order ${id} not confirmed ($1)"
  ok "order ${id} CONFIRMED ($1)"
}

log "Apply the add-on as rendered for aws-dev (local volumes instead of EBS)"
for ns in shopflow-data shopflow-dev; do
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
done
yq '(select(.kind == "StorageClass") | .provisioner) = "rancher.io/local-path"
  | del(select(.kind == "StorageClass") | .parameters)' "$1" >"$tmp/nats.yaml"
kubectl -n shopflow-data apply --server-side -f "$tmp/nats.yaml"
kubectl -n shopflow-data rollout status statefulset/nats --timeout=5m
# Pas d'écart permanent dans Argo CD une fois les valeurs par défaut posées.
kubectl -n shopflow-data diff --server-side -f "$tmp/nats.yaml" || fail "rendered manifests drift once applied"
zones="$(for node in $(kubectl -n shopflow-data get pods -l app.kubernetes.io/name=nats \
  -o jsonpath='{.items[*].spec.nodeName}'); do
  kubectl get node "$node" -o jsonpath='{.metadata.labels.topology\.kubernetes\.io/zone}{"\n"}'
done | sort -u | wc -l)"
[[ "$zones" -eq 3 ]] || fail "servers spread over ${zones} zone(s), expected 3"
ok "3 servers in 3 zones, no drift"

log "Deploy orders and inventory with the aws-dev values"
# PostgreSQL de la boucle de dev à la place de RDS : l'outbox d'orders garde les événements pendant une panne.
yq 'select(.metadata.name == "postgres")' "${ROOT}/deploy/dev/data.yaml" | kubectl apply -f - >/dev/null
password="$(yq 'select(.kind == "Secret" and .metadata.name == "postgres") | .stringData.password' "${ROOT}/deploy/dev/data.yaml")"
kubectl -n shopflow-dev create secret generic orders-database --dry-run=client -o yaml \
  --from-literal="url=postgres://orders:${password}@postgres.shopflow-data.svc.cluster.local:5432/orders?sslmode=disable" \
  | kubectl apply -f - >/dev/null
kubectl -n shopflow-data rollout status deploy/postgres --timeout=3m
for svc in orders inventory; do
  values=(-f "${ROOT}/deploy/helm/values/${svc}/values.yaml" -f "${ROOT}/deploy/helm/values/${svc}/values-dev.yaml")
  [[ -f "${ROOT}/deploy/helm/values/${svc}/values-aws-dev.yaml" ]] \
    && values+=(-f "${ROOT}/deploy/helm/values/${svc}/values-aws-dev.yaml")
  helm upgrade --install "$svc" "${ROOT}/deploy/helm/microservice" --namespace shopflow-dev "${values[@]}" \
    --set "image.repository=shopflow-${svc}" --set image.tag=e2e \
    --set externalSecrets.enabled=false --set telemetry.enabled=false --set keda.enabled=false >/dev/null
done
for svc in orders inventory; do
  kubectl -n shopflow-dev rollout status "deploy/${svc}" --timeout=3m
done

# Deux clients identiques, au label près : celui d'un service autorisé et un pod quelconque.
for pod in nats-client:orders intruder:intruder; do
  kubectl -n shopflow-dev run "${pod%%:*}" --image="$NATS_BOX" --labels="app.kubernetes.io/name=${pod##*:}" \
    --restart=Never --command -- sleep 3600 >/dev/null
done
kubectl -n shopflow-dev wait pod/nats-client pod/intruder --for=condition=Ready --timeout=3m >/dev/null

log "Only orders and inventory reach the bus"
retry 30 box nats-client nc -z -w 3 nats.shopflow-data.svc.cluster.local 4222 || fail "allowed client is blocked"
for port in 4222 6222 8222; do
  if box intruder nc -z -w 3 nats-headless.shopflow-data.svc.cluster.local "$port"; then
    fail "an unrelated pod reaches port ${port}"
  fi
done
ok "NetworkPolicy enforced"

log "Saga over the replicated stream"
kubectl -n shopflow-dev port-forward deploy/orders 18082:8080 >/dev/null &
forwards+=($!)
retry 30 curl -fsS -o /dev/null http://127.0.0.1:18082/readyz || fail "orders is not ready"
order_is_confirmed "three servers"
retry 60 stream_replicated || fail "stream ORDERS is not replicated on 3 servers: $(stream)"
ok "stream ORDERS has 3 in-sync replicas"

leader="$(stream | jq -r .cluster.leader)"
before="$(messages)"
log "Kill the stream leader ${leader}"
kubectl -n shopflow-data delete pod "$leader" --grace-period=0 --force 2>/dev/null
order_is_confirmed "after losing ${leader}"
kubectl -n shopflow-data rollout status statefulset/nats --timeout=3m
retry 90 stream_replicated || fail "stream did not recover its 3 replicas: $(stream)"
after="$(messages)"
[[ "$after" -ge $((before + 2)) ]] || fail "messages lost: ${before} before, ${after} after"
ok "${after} messages, 3 in-sync replicas again"

log "Delete every server at once: messages come back from the volumes"
kubectl -n shopflow-data delete pod -l app.kubernetes.io/name=nats >/dev/null
kubectl -n shopflow-data rollout status statefulset/nats --timeout=5m
retry 90 stream_replicated || fail "stream did not come back: $(stream)"
[[ "$(messages)" -ge "$after" ]] || fail "messages lost: ${after} before, $(messages) after"
retry 60 curl -fsS -o /dev/null http://127.0.0.1:18082/readyz || fail "orders did not reconnect"
order_is_confirmed "after a full restart"

log "NATS add-on OK"
