#!/usr/bin/env bash
# Installe Argo CD (chart Helm OCI officiel) puis l'Application racine app-of-apps.
# Usage : ./scripts/argocd-up.sh            (suit la branche par défaut)
#         REVISION=<sha|branche> ./scripts/argocd-up.sh   (teste une révision précise)
#         ROOT_APP=false ./scripts/argocd-up.sh           (Argo CD seul, sans Application racine)
set -euo pipefail

ARGOCD_CHART_VERSION="${ARGOCD_CHART_VERSION:-10.20.9}"
REVISION="${REVISION:-HEAD}"
ROOT_APP="${ROOT_APP:-true}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log() { printf '\033[36m==>\033[0m %s\n' "$*"; }

# Route vers l'interface uniquement si le Gateway partagé existe (scripts/gateway-up.sh).
route=()
if kubectl -n envoy-gateway-system get gateway shopflow >/dev/null 2>&1; then
  route=(--set server.httproute.enabled=true)
fi

log "Installing Argo CD chart ${ARGOCD_CHART_VERSION}"
helm upgrade --install argocd oci://ghcr.io/argoproj/argo-helm/argo-cd \
  --version "$ARGOCD_CHART_VERSION" \
  --namespace argocd --create-namespace \
  -f "${ROOT}/deploy/argocd/install/values.yaml" "${route[@]}" \
  --wait --timeout 10m

# Jeton GitHub (lecture des PR) du générateur des previews, s'il est fourni : GITHUB_TOKEN en CI.
# Sur EKS, le même Secret est projeté par External Secrets (docs/platform/previews.md).
if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  kubectl -n argocd create secret generic github-token --from-literal=token="$GITHUB_TOKEN" \
    --dry-run=client -o yaml | kubectl apply -f -
fi

if [[ "$ROOT_APP" == "true" ]]; then
  log "Applying the root Application (revision ${REVISION})"
  sed "s|targetRevision: HEAD|targetRevision: ${REVISION}|" "${ROOT}/deploy/argocd/root.yaml" | kubectl apply -f -
fi

cat <<MSG

Argo CD est installé. Mot de passe admin initial :
  kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
Interface (via le Gateway « shopflow ») : http://argocd.localhost
MSG
