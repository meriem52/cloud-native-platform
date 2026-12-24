#!/usr/bin/env bash
# Politiques as code, vérifiées hors cluster (CI « Policies ») :
#   1. tests unitaires Kyverno (pods et contrôleurs conformes ou non) ;
#   2. les manifestes réels des 4 services (chart + valeurs dev et prod, smoke test compris) passent les
#      politiques des namespaces de services ;
#   3. tests unitaires des règles Rego, puis conftest sur tous les fichiers Terraform.
# Prérequis : kyverno, conftest, helm, yq (mikefarah).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KYVERNO_DIR="${ROOT}/deploy/platform/addons/kyverno"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$ROOT"

echo "--- kyverno test"
kyverno test "${KYVERNO_DIR}/tests"

echo "--- manifestes des services"
cat >"${WORK}/namespaces.yaml" <<'YAML'
apiVersion: cli.kyverno.io/v1alpha1
kind: Values
namespaceSelector:
  - name: shopflow-dev
    labels: {shopflow.io/workloads: "true"}
  - name: shopflow-prod
    labels: {shopflow.io/workloads: "true"}
YAML
for env in dev prod; do
  for svc in catalog orders gateway inventory analytics web; do
    helm template "$svc" deploy/helm/microservice --kube-version 1.33.0 \
      -f "deploy/helm/values/${svc}/values.yaml" -f "deploy/helm/values/${svc}/values-${env}.yaml" \
      --set smokeTest.enabled=true --set image.tag=1.0.0 \
      | yq ".metadata.namespace = \"shopflow-${env}\"" >"${WORK}/${env}-${svc}.yaml"
  done
done
resources=()
for f in "${WORK}"/{dev,prod}-*.yaml; do resources+=(--resource "$f"); done
kyverno apply "${KYVERNO_DIR}/manifests/common/" --values-file "${WORK}/namespaces.yaml" "${resources[@]}"

echo "--- conftest (Terraform)"
conftest verify --policy policy/terraform
mapfile -t tf_files < <(git ls-files 'infra/terraform/*.tf')
conftest test --parser hcl2 --policy policy/terraform "${tf_files[@]}"
