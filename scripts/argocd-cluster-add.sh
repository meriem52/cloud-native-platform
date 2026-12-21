#!/usr/bin/env bash
# Enregistre un cluster EKS dans Argo CD : génère le Secret de cluster à partir du nom et des labels
# versionnés (deploy/argocd/clusters/<cluster>.yaml) et de la sortie Terraform argocd_cluster, puis
# l'applique dans le namespace argocd du contexte kubectl courant (celui d'Argo CD).
# Le Secret ne contient aucun identifiant : Argo CD assume un rôle IAM (awsAuthConfig).
# Usage : ./scripts/argocd-cluster-add.sh <cluster>
#         DRY_RUN=true ./scripts/argocd-cluster-add.sh <cluster>          (affiche le Secret, n'applique rien)
#         TF_OUTPUT_FILE=<json> ./scripts/argocd-cluster-add.sh <cluster> (sortie Terraform déjà exportée :
#           terraform output -json argocd_cluster)
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <cluster>" >&2
  exit 2
fi
cluster="$1"
DRY_RUN="${DRY_RUN:-false}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
definition="${ROOT}/deploy/argocd/clusters/${cluster}.yaml"

die() { echo "error: $*" >&2; exit 1; }

[[ -f "$definition" ]] || die "unknown cluster '${cluster}': ${definition} not found"
[[ "$(yq '.name' "$definition")" == "$cluster" ]] || die "${definition}: 'name' must be '${cluster}'"

if [[ -n "${TF_OUTPUT_FILE:-}" ]]; then
  output="$(cat "$TF_OUTPUT_FILE")"
else
  output="$(terraform -chdir="${ROOT}/$(yq '.terraformRoot' "$definition")" output -json argocd_cluster)"
fi

# Sortie nulle : le rôle d'accès n'a pas été créé (argocd_hub_principal_arns vide).
jq -e 'type == "object" and ([.cluster_name, .server, .ca_data, .role_arn] | all(type == "string" and . != ""))' \
  <<<"$output" >/dev/null \
  || die "Terraform output 'argocd_cluster' is empty or incomplete: set argocd_hub_principal_arns and apply first"
jq -e '.server | test("^https://[^/]+\\.eks\\.amazonaws\\.com$")' <<<"$output" >/dev/null \
  || die "unexpected EKS endpoint: $(jq -r '.server' <<<"$output")"

labels="$(yq -o=json '.labels' "$definition")"
secret="$(jq --arg name "$cluster" --argjson labels "$labels" '{
  apiVersion: "v1",
  kind: "Secret",
  metadata: {
    name: ("cluster-" + $name),
    namespace: "argocd",
    labels: ({"argocd.argoproj.io/secret-type": "cluster"} + $labels)
  },
  type: "Opaque",
  stringData: {
    name: $name,
    server: .server,
    config: ({
      awsAuthConfig: {clusterName: .cluster_name, roleARN: .role_arn},
      tlsClientConfig: {insecure: false, caData: .ca_data}
    } | tojson)
  }
}' <<<"$output")"

if [[ "$DRY_RUN" == "true" ]]; then
  yq -p=json -o=yaml '.' <<<"$secret"
else
  kubectl apply -f - <<<"$secret"
fi
