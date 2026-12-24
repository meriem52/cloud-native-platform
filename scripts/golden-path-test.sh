#!/usr/bin/env bash
# Teste le golden path (templates/golden-path, ADR 0026) comme le ferait Backstage : rend le gabarit
# avec des valeurs d'exemple, puis compile et teste le service, vérifie go.mod, rend le chart pour
# chaque environnement et valide la fiche catalogue. Avec DOCKER_BUILD=1, construit aussi l'image.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMPLATE="${ROOT}/templates/golden-path"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

NAME=sample-svc
mkdir -p "${OUT}/services" "${OUT}/deploy/helm/values"

# Rendu : substitution des seules variables du gabarit, comme fetch:template (nunjucks). Les motifs
# sont littéraux (« ${{ … }} » de Backstage), d'où les guillemets simples.
# shellcheck disable=SC2016
render() {
  local src=$1 dst=$2
  cp -R "$src" "$dst"
  find "$dst" -type f -print0 | xargs -0 sed -i \
    -e "s/\${{ values.name }}/${NAME}/g" \
    -e 's/\${{ values.description }}/Service d exemple du golden path./g' \
    -e 's/\${{ values.owner }}/group:platform/g' \
    -e 's/\${{ values.team }}/platform/g'
  if grep -rn '\${{' "$dst"; then
    echo "variable de gabarit non rendue" >&2
    exit 1
  fi
}
render "${TEMPLATE}/skeleton/service" "${OUT}/services/${NAME}"
render "${TEMPLATE}/skeleton/values" "${OUT}/deploy/helm/values/${NAME}"

echo "==> Service Go"
(
  cd "${OUT}/services/${NAME}"
  go vet ./...
  go test -race -count=1 ./...
  go build -o /dev/null ./cmd/app
  # Les dépendances du gabarit sont exactement celles du code : rien à ajouter ni à retirer.
  go mod tidy -diff
)

echo "==> Chart, pour chaque environnement"
for env in dev staging prod; do
  helm template "$NAME" "${ROOT}/deploy/helm/microservice" --kube-version 1.33.0 --namespace "shopflow-${env}" \
    -f "${OUT}/deploy/helm/values/${NAME}/values.yaml" -f "${OUT}/deploy/helm/values/${NAME}/values-${env}.yaml" \
    --set image.tag=sha-0000000000000000000000000000000000000000 > "${OUT}/${env}.yaml"
done
kubeconform -strict -summary -ignore-missing-schemas "${OUT}"/{dev,staging,prod}.yaml
test "$(yq 'select(.kind == "Deployment") | .metadata.labels["shopflow.io/team"]' "${OUT}/prod.yaml")" = platform
test "$(yq 'select(.kind == "Rollout") | .kind' "${OUT}/prod.yaml")" = Rollout

echo "==> Fiche catalogue"
python3 "${ROOT}/tools/backstage/validate_catalog.py" --extra "${OUT}/services/${NAME}/catalog-info.yaml"

if [[ "${DOCKER_BUILD:-0}" == 1 ]]; then
  echo "==> Image"
  docker build -q -t "golden-path/${NAME}:test" "${OUT}/services/${NAME}"
  user="$(docker inspect -f '{{.Config.User}}' "golden-path/${NAME}:test")"
  [[ "$user" == nonroot:nonroot ]] || { echo "image non conforme : utilisateur ${user}" >&2; exit 1; }
fi
echo "ok: golden path rendu, compilé, testé et déployable"
