#!/usr/bin/env bash
# Crée (ou réutilise) le cluster kind « shopflow » avec un registre local et ingress-nginx.
# Idempotent : relancer le script ne casse rien.
set -euo pipefail

CLUSTER="${CLUSTER:-shopflow}"
REG_NAME="kind-registry"
REG_PORT="${REG_PORT:-5001}"
INGRESS_NGINX_VERSION="${INGRESS_NGINX_VERSION:-controller-v1.13.3}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log() { printf '\033[36m==>\033[0m %s\n' "$*"; }

# 1. Registre local (https://kind.sigs.k8s.io/docs/user/local-registry/)
if [[ "$(docker inspect -f '{{.State.Running}}' "$REG_NAME" 2>/dev/null || true)" != "true" ]]; then
  log "Starting local registry on localhost:${REG_PORT}"
  docker run -d --restart=always -p "127.0.0.1:${REG_PORT}:5000" --network bridge --name "$REG_NAME" registry:2 >/dev/null
fi

# 2. Cluster
if ! kind get clusters | grep -qx "$CLUSTER"; then
  log "Creating kind cluster ${CLUSTER}"
  kind create cluster --name "$CLUSTER" --config "${ROOT}/deploy/kind/cluster.yaml" --wait 120s
else
  log "Cluster ${CLUSTER} already exists"
fi

# 3. Les nœuds résolvent localhost:${REG_PORT} vers le registre
for node in $(kind get nodes --name "$CLUSTER"); do
  docker exec "$node" mkdir -p "/etc/containerd/certs.d/localhost:${REG_PORT}"
  printf '[host."http://%s:5000"]\n' "$REG_NAME" |
    docker exec -i "$node" cp /dev/stdin "/etc/containerd/certs.d/localhost:${REG_PORT}/hosts.toml"
done
if [[ "$(docker inspect -f '{{json .NetworkSettings.Networks.kind}}' "$REG_NAME")" == "null" ]]; then
  docker network connect kind "$REG_NAME"
fi
kubectl apply -f - >/dev/null <<YAML
apiVersion: v1
kind: ConfigMap
metadata:
  name: local-registry-hosting
  namespace: kube-public
data:
  localRegistryHosting.v1: |
    host: "localhost:${REG_PORT}"
    help: "https://kind.sigs.k8s.io/docs/user/local-registry/"
YAML

# 4. ingress-nginx (manifeste officiel pour kind)
log "Installing ingress-nginx ${INGRESS_NGINX_VERSION}"
kubectl apply -f "https://raw.githubusercontent.com/kubernetes/ingress-nginx/${INGRESS_NGINX_VERSION}/deploy/static/provider/kind/deploy.yaml" >/dev/null
kubectl -n ingress-nginx rollout status deployment/ingress-nginx-controller --timeout=180s

log "Cluster ready"
kubectl get nodes -o wide
