#!/usr/bin/env bash
# Écrit l'EnvironmentConfig shopflow-rds d'un cluster EKS (réseau des bases Crossplane, ADR 0025) depuis
# la sortie Terraform « crossplane » de sa racine (deploy/argocd/clusters/<cluster>.yaml, terraformRoot).
# À lancer après chaque apply qui change le réseau, puis à committer (Argo CD l'applique).
#   scripts/crossplane-environment.sh aws-dev
#   TF_OUTPUT_FILE=out.json scripts/crossplane-environment.sh aws-dev   (sortie déjà extraite, CI)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cluster="${1:?usage: $0 <cluster>}"
definition="${ROOT}/deploy/argocd/clusters/${cluster}.yaml"
[[ -f "$definition" ]] || { echo "cluster inconnu : ${cluster}" >&2; exit 2; }

if [[ -n "${TF_OUTPUT_FILE:-}" ]]; then
  output="$(cat "$TF_OUTPUT_FILE")"
else
  output="$(terraform -chdir="${ROOT}/$(yq '.terraformRoot' "$definition")" output -json crossplane)"
fi
for key in region db_subnet_group_name security_group_id; do
  jq -e --arg k "$key" '.[$k] | strings | length > 0' <<<"$output" >/dev/null \
    || { echo "sortie Terraform « crossplane » incomplète : ${key}" >&2; exit 1; }
done

out="${ROOT}/deploy/platform/clusters/${cluster}/manifests/crossplane/environment.yaml"
mkdir -p "$(dirname "$out")"
{
  echo "# Réseau des bases Crossplane du cluster ${cluster} : généré par scripts/crossplane-environment.sh"
  echo "# depuis la sortie Terraform « crossplane » ($(yq '.terraformRoot' "$definition")). Ne pas éditer."
  jq '{
    apiVersion: "apiextensions.crossplane.io/v1beta1",
    kind: "EnvironmentConfig",
    metadata: {name: "shopflow-rds", annotations: {"argocd.argoproj.io/sync-wave": "1"}},
    data: {region: .region, dbSubnetGroupName: .db_subnet_group_name, securityGroupIds: [.security_group_id]}
  }' <<<"$output" | yq -P '.'
} > "$out"
echo "écrit : ${out#"${ROOT}/"}"
