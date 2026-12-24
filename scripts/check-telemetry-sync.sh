#!/usr/bin/env bash
# Le package internal/telemetry est copié dans chaque service Go (chaque image est construite
# depuis le dossier du service). Ce contrôle garantit que les copies restent identiques.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ref="${ROOT}/services/catalog/internal/telemetry"
status=0
for svc in gateway orders; do
  if ! diff -ru "$ref" "${ROOT}/services/${svc}/internal/telemetry"; then
    echo "error: services/${svc}/internal/telemetry differs from services/catalog/internal/telemetry" >&2
    status=1
  fi
done
exit "$status"
