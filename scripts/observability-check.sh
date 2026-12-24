#!/usr/bin/env bash
# Vérifications hors cluster de la configuration d'observabilité (exécutées par la CI) :
#   1. les artefacts générés sont à jour (scripts/observability-generate.sh, puis git diff) ;
#   2. toutes les PrometheusRule passent promtool check rules, et les tests unitaires d'alertes ;
#   3. la configuration Alertmanager est valide et route chaque sévérité vers le bon receiver.
# Prérequis : sloth, promtool, amtool, yq (mikefarah) et python3 dans le PATH.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KPS="${ROOT}/deploy/platform/addons/kube-prometheus-stack"
BUILD="${ROOT}/build"
cd "$ROOT"

echo "--- génération"
SLOTH_BIN="${SLOTH_BIN:-sloth}" ./scripts/observability-generate.sh
if ! git diff --exit-code -- deploy/observability "${KPS}/manifests/common"; then
  echo "::error::artefacts d'observabilité obsolètes : lancer scripts/observability-generate.sh et commiter" >&2
  exit 1
fi
untracked="$(git ls-files --others --exclude-standard -- deploy/observability "${KPS}/manifests/common")"
if [ -n "$untracked" ]; then
  echo "$untracked"
  echo "::error::fichiers générés non commités" >&2
  exit 1
fi

echo "--- règles Prometheus"
rm -rf "${BUILD}/rules" && mkdir -p "${BUILD}/rules"
for f in "${KPS}"/manifests/common/*.yaml; do
  [ "$(yq '.kind' "$f")" = "PrometheusRule" ] || continue
  yq '.spec' "$f" >"${BUILD}/rules/$(basename "$f")"
done
promtool check rules "${BUILD}"/rules/*.yaml
(cd deploy/observability/tests && promtool test rules ./*.test.yaml)

echo "--- Alertmanager"
yq '.alertmanager.config' "${KPS}/values.yaml" >"${BUILD}/alertmanager.yaml"
amtool check-config "${BUILD}/alertmanager.yaml"
route() {
  local expected="$1"; shift
  local got
  got="$(amtool config routes test --config.file="${BUILD}/alertmanager.yaml" "$@")"
  if [ "$got" != "$expected" ]; then
    echo "::error::route $* → ${got} (attendu ${expected})" >&2
    exit 1
  fi
  echo "ok: $* → ${got}"
}
route oncall-page severity=critical sloth_service=gateway sloth_slo=requests-availability
route team-tickets severity=warning sloth_service=orders sloth_slo=requests-latency
route "null" alertname=Watchdog severity=none
route default severity=info alertname=KubeletTooManyPods
