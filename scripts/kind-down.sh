#!/usr/bin/env bash
# Supprime le cluster kind et le registre local.
set -euo pipefail
kind delete cluster --name "${CLUSTER:-shopflow}"
docker rm -f kind-registry >/dev/null 2>&1 || true
