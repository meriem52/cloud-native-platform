#!/usr/bin/env bash
# Rend le chart pour chaque service et chaque environnement, puis valide les manifests :
# kubeconform (schémas Kubernetes, mode strict) et kube-score (bonnes pratiques).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHART="${ROOT}/deploy/helm/microservice"
KUBE_VERSION="${KUBE_VERSION:-1.33.0}"
OUT="$(mktemp -d)"
mkdir -p "${OUT}/score"
trap 'rm -rf "$OUT"' EXIT

helm lint --strict "$CHART"
helm unittest "$CHART"

for values_dir in "${ROOT}"/deploy/helm/values/*/; do
  svc="$(basename "$values_dir")"
  for env in dev staging prod; do
    helm template "$svc" "$CHART" --namespace shopflow --kube-version "$KUBE_VERSION" \
      -f "${values_dir}values.yaml" -f "${values_dir}values-${env}.yaml" \
      --set smokeTest.enabled=true > "${OUT}/${svc}-${env}.yaml"
  done
  # kube-score ignore les Rollout (CRD) : il évalue la prod par son Deployment équivalent.
  helm template "$svc" "$CHART" --namespace shopflow --kube-version "$KUBE_VERSION" \
    -f "${values_dir}values.yaml" -f "${values_dir}values-prod.yaml" \
    --set smokeTest.enabled=true --set rollout.enabled=false > "${OUT}/score/${svc}-prod.yaml"
  # Clusters distants : mêmes fichiers de valeurs que l'ApplicationSet shopflow-services
  # (communes, environnement du cluster, puis values-<cluster>.yaml s'il existe).
  for definition in "${ROOT}"/deploy/argocd/clusters/*.yaml; do
    cluster="$(basename "$definition" .yaml)"
    env="$(yq '.labels["shopflow.io/env"] // ""' "$definition")"
    [[ -n "$env" ]] || continue
    values=(-f "${values_dir}values.yaml" -f "${values_dir}values-${env}.yaml")
    [[ -f "${values_dir}values-${cluster}.yaml" ]] && values+=(-f "${values_dir}values-${cluster}.yaml")
    helm template "$svc" "$CHART" --namespace "shopflow-${env}" --kube-version "$KUBE_VERSION" \
      "${values[@]}" --set smokeTest.enabled=true > "${OUT}/${svc}-${cluster}.yaml"
  done
  # Argo CD ignore un fichier de valeurs absent : un nom mal orthographié passerait inaperçu.
  for f in "${values_dir}"values-*.yaml; do
    target="$(basename "$f" .yaml)"; target="${target#values-}"
    [[ "$target" == dev || "$target" == staging || "$target" == prod || -f "${ROOT}/deploy/argocd/clusters/${target}.yaml" ]] \
      || { echo "error: ${f}: '${target}' is neither an environment nor a cluster" >&2; exit 1; }
  done
done

# Socle des previews de PR (deploy/previews/chart), rendu pour une PR fictive.
PREVIEW_CHART="${ROOT}/deploy/previews/chart"
helm lint --strict "$PREVIEW_CHART" --set number=1
helm template preview "$PREVIEW_CHART" --kube-version "$KUBE_VERSION" --set number=1 > "${OUT}/preview-base.yaml"

# Sur un cluster de profil aws, le listener http ne sert qu'à la redirection : toute route de service
# doit viser le listener https, avec un nom explicite.
for definition in "${ROOT}"/deploy/argocd/clusters/*.yaml; do
  [[ "$(yq '.labels["shopflow.io/profile"]' "$definition")" == aws ]] || continue
  for f in "${OUT}"/*-"$(basename "$definition")"; do
    bad="$(yq 'select(.kind == "HTTPRoute") | select(((.spec.hostnames // []) | length) == 0 or
      ([.spec.parentRefs[] | select(.sectionName != "https")] | length) > 0) | .metadata.name' "$f")"
    [[ -z "$bad" ]] || { echo "error: $(basename "$f"): HTTPRoute ${bad} must use the https listener and set hostnames" >&2; exit 1; }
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
kube-score score "${OUT}"/score/*-prod.yaml \
  --ignore-container-cpu-limit \
  --ignore-test container-image-pull-policy \
  --ignore-test deployment-has-host-podantiaffinity \
  --output-format ci
