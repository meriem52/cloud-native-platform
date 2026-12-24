#!/usr/bin/env bash
# Journée de chaos (ADR 0020) : vérifie l'état stable, lance une expérience Chaos Mesh sous charge k6,
# puis la retire et vérifie le retour à l'état stable. Protocole et résultats : docs/chaos/experiments.md.
#
#   scripts/chaos-gameday.sh pod-kill-orders|network-delay-catalog|nats-partition [durée k6]
#
# Prérequis : contexte kubectl sur un cluster avec l'add-on chaos-mesh et ShopFlow en dev, k6.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EXPERIMENT="${1:?usage: $0 <expérience> [durée]}"
DURATION="${2:-6m}"
NAMESPACE=shopflow-dev
MANIFEST="${ROOT}/deploy/chaos/${EXPERIMENT}.yaml"
PORT=18080

[[ -f "$MANIFEST" ]] || { echo "expérience inconnue : ${EXPERIMENT}" >&2; ls "${ROOT}/deploy/chaos" >&2; exit 2; }

# Garde-fou : Chaos Mesh n'injecte que dans les namespaces annotés, jamais la prod.
inject="$(kubectl get ns "$NAMESPACE" -o jsonpath='{.metadata.annotations.chaos-mesh\.org/inject}')"
[[ "$inject" == enabled ]] || { echo "${NAMESPACE} n'est pas ouvert au chaos (chaos-mesh.org/inject=${inject:-absent})" >&2; exit 1; }

kubectl -n "$NAMESPACE" port-forward svc/gateway "${PORT}:80" >/dev/null 2>&1 &
pf=$!
cleanup() {
  kubectl delete -f "$MANIFEST" --ignore-not-found >/dev/null || true
  kill "$pf" 2>/dev/null || true
}
trap cleanup EXIT
sleep 3

echo "==> État stable avant l'expérience"
BASE_URL="http://localhost:${PORT}" "${ROOT}/scripts/smoke-test.sh"

echo "==> Charge k6 (${DURATION}) et injection de ${EXPERIMENT} après 1 minute"
k6 run -q -e BASE_URL="http://localhost:${PORT}" -e RATE=10 -e DURATION="$DURATION" \
  --summary-export "/tmp/chaos-${EXPERIMENT}.json" "${ROOT}/tests/load/shopflow.js" &
k6pid=$!
sleep 60
kubectl apply -f "$MANIFEST"
k6rc=0
wait "$k6pid" || k6rc=$?
kubectl delete -f "$MANIFEST" --ignore-not-found

echo "==> Retour à l'état stable"
for svc in catalog orders inventory gateway; do
  kubectl -n "$NAMESPACE" rollout status "deploy/${svc}" --timeout=3m
done
BASE_URL="http://localhost:${PORT}" "${ROOT}/scripts/smoke-test.sh"

jq -r '"requêtes: \(.metrics.http_reqs.count), erreurs: \(.metrics.http_req_failed.value * 100) %"' \
  "/tmp/chaos-${EXPERIMENT}.json"
if [[ $k6rc -ne 0 ]]; then
  echo "Seuils SLO franchis pendant l'expérience : hypothèse réfutée, à consigner dans docs/chaos/experiments.md."
  exit "$k6rc"
fi
echo "Hypothèse tenue : seuils SLO respectés pendant ${EXPERIMENT}."
