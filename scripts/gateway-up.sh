#!/usr/bin/env bash
# Installe le contrôleur d'entrée Gateway API (Envoy Gateway) et le Gateway partagé « shopflow »
# à partir de la définition GitOps de l'add-on : même chart, même version épinglée, mêmes valeurs
# et mêmes manifestes que l'Application Argo CD « envoy-gateway-<cluster> ». Argo CD peut ensuite
# reprendre la main sans recréer les ressources (même nom de release).
# Usage : ./scripts/gateway-up.sh            (profil local, contexte kubectl courant)
#         PROFILE=<profil> ./scripts/gateway-up.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ADDON="${ROOT}/deploy/platform/addons/envoy-gateway"
PROFILE="${PROFILE:-local}"

log() { printf '\033[36m==>\033[0m %s\n' "$*"; }
field() { sed -n "s/^  $1: *//p" "${ADDON}/addon.yaml"; }

namespace="$(sed -n 's/^namespace: *//p' "${ADDON}/addon.yaml")"
chart="oci://$(field repoURL)/$(field name)"
version="$(field version)"

values=(-f "${ADDON}/values.yaml")
[[ -f "${ADDON}/values-${PROFILE}.yaml" ]] && values+=(-f "${ADDON}/values-${PROFILE}.yaml")

log "Installing Envoy Gateway ${version} (${chart})"
helm upgrade --install envoy-gateway "$chart" --version "$version" \
  --namespace "$namespace" --create-namespace "${values[@]}" \
  --wait --timeout 5m

log "Applying GatewayClass and Gateway (profile ${PROFILE})"
kubectl apply -f "${ADDON}/manifests/${PROFILE}/"
kubectl wait gatewayclass/envoy-gateway --for=condition=Accepted --timeout=2m
kubectl -n "$namespace" wait gateway/shopflow --for=condition=Programmed --timeout=3m
kubectl -n "$namespace" get gateway shopflow
