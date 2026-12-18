#!/usr/bin/env bash
# Rend le chart pour chaque service et chaque environnement, puis valide les manifests :
# kubeconform (schémas Kubernetes, mode strict) et kube-score (bonnes pratiques).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHART="${ROOT}/deploy/helm/microservice"
KUBE_VERSION="${KUBE_VERSION:-1.33.0}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

helm lint --strict "$CHART"
helm unittest "$CHART"

for values_dir in "${ROOT}"/deploy/helm/values/*/; do
  svc="$(basename "$values_dir")"
  for env in dev prod; do
    helm template "$svc" "$CHART" --namespace shopflow --kube-version "$KUBE_VERSION" \
      -f "${values_dir}values.yaml" -f "${values_dir}values-${env}.yaml" \
      --set smokeTest.enabled=true > "${OUT}/${svc}-${env}.yaml"
  done
done

# Schémas des CRD (HTTPRoute de Gateway API) : catalogue communautaire datreeio/CRDs-catalog.
CRD_SCHEMAS="${CRD_SCHEMAS:-https://raw.githubusercontent.com/datreeio/CRDs-catalog/main}"
kubeconform -strict -summary -kubernetes-version "$KUBE_VERSION" \
  -schema-location default \
  -schema-location "${CRD_SCHEMAS}/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
  "${OUT}"/*.yaml

# Choix assumés (voir deploy/helm/README.md) :
#  - pas de limite CPU, pour éviter le throttling ;
#  - tags immuables (SHA / digest) : la pull policy IfNotPresent est sûre ;
#  - répartition par topologySpreadConstraints plutôt que podAntiAffinity.
kube-score score "${OUT}"/*-prod.yaml \
  --ignore-container-cpu-limit \
  --ignore-test container-image-pull-policy \
  --ignore-test deployment-has-host-podantiaffinity \
  --output-format ci
