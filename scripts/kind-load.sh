#!/usr/bin/env bash
# Construit les images des services et les pousse dans le registre local du cluster kind.
# Usage : ./scripts/kind-load.sh [service...]   (tous les services par défaut)
set -euo pipefail

REG="localhost:${REG_PORT:-5001}"
TAG="${TAG:-dev}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
services=("$@")
[[ ${#services[@]} -gt 0 ]] || services=(catalog orders gateway inventory analytics web)

for svc in "${services[@]}"; do
  image="${REG}/shopflow-${svc}:${TAG}"
  printf '\033[36m==>\033[0m %s\n' "$image"
  docker build -q --build-arg VERSION="$TAG" -t "$image" "${ROOT}/services/${svc}" >/dev/null
  docker push -q "$image" >/dev/null
done
