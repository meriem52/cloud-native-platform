#!/usr/bin/env bash
# Régénère les artefacts d'observabilité versionnés à partir de leurs sources :
#   tools/observability/dashboards.py  → deploy/observability/dashboards/*.json
#   dashboards/*.json                  → ConfigMaps grafana_dashboard (provisionnées par le sidecar)
#   deploy/observability/slos/*.yaml   → PrometheusRule Sloth (enregistrements SLI et alertes multi-burn-rate)
# La CI relance ce script et échoue si le résultat diffère de ce qui est commité.
# Prérequis : python3, sloth (SLOTH_BIN), yq.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${ROOT}/deploy/observability"
OUT="${ROOT}/deploy/platform/addons/kube-prometheus-stack/manifests/common"
SLOTH="${SLOTH_BIN:-sloth}"

python3 "${ROOT}/tools/observability/dashboards.py" "${SRC}/dashboards"

rm -f "${OUT}"/dashboard-*.yaml "${OUT}"/slo-*.yaml
for json in "${SRC}"/dashboards/*.json; do
  name="$(basename "$json" .json)"
  python3 - "$json" "$name" >"${OUT}/dashboard-${name}.yaml" <<'PY'
import json, sys
path, name = sys.argv[1], sys.argv[2]
body = open(path, encoding="utf-8").read()
json.loads(body)  # JSON invalide : échec immédiat
print("# Généré par scripts/observability-generate.sh depuis deploy/observability/dashboards/ : ne pas éditer.")
print("apiVersion: v1\nkind: ConfigMap\nmetadata:")
print(f"  name: grafana-dashboard-{name}\n  namespace: observability")
print('  labels:\n    grafana_dashboard: "1"\n  annotations:\n    grafana_folder: ShopFlow\ndata:')
print(f"  {name}.json: |")
for line in body.splitlines():
    print(f"    {line}" if line else "")
PY
done

for spec in "${SRC}"/slos/*.yaml; do
  name="$(basename "$spec" .yaml)"
  "$SLOTH" generate --input "$spec" --out "${OUT}/slo-${name}.yaml" >/dev/null 2>&1
done
echo "observability artefacts regenerated in ${OUT#"${ROOT}/"}"
