#!/usr/bin/env bash
# Rend hors cluster ce qu'Argo CD appliquerait pour les add-ons plateforme d'un cluster :
# chart épinglé (addon.yaml, ou addon.<profil>.yaml pour un add-on propre au profil) + values.yaml
# + values-<profil>.yaml + clusters/<cluster>/<add-on>.yaml,
# puis les manifestes manifests/<profil>/ et clusters/<cluster>/manifests/<add-on>/, dans le même ordre
# que l'ApplicationSet platform-addons.
# Sert à valider en CI un profil sans cluster réel (ex. aws) et à relire un changement de valeurs.
# Usage : ./scripts/platform-render.sh <cluster> <profil> <dossier de sortie>
#   ex. ./scripts/platform-render.sh aws-dev aws /tmp/render  →  /tmp/render/<add-on>.yaml
set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "usage: $0 <cluster> <profile> <output-dir>" >&2
  exit 2
fi
cluster="$1" profile="$2" out="$3"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLATFORM="${ROOT}/deploy/platform"
mkdir -p "$out"

# Une valeur propre à un cluster pour un add-on inexistant serait ignorée en silence par Argo CD.
if [[ -d "${PLATFORM}/clusters/${cluster}" ]]; then
  for f in "${PLATFORM}/clusters/${cluster}"/*.yaml; do
    addon="$(basename "$f" .yaml)"
    [[ -f "${PLATFORM}/addons/${addon}/addon.yaml" || -f "${PLATFORM}/addons/${addon}/addon.${profile}.yaml" ]] \
      || { echo "error: ${f}: add-on '${addon}' is unknown or not enabled for profile '${profile}'" >&2; exit 1; }
  done
fi

append_manifests() { # <dossier> <fichier rendu>
  # Argo CD échoue si le dossier manque : on le signale ici, avant le déploiement.
  [[ -d "$1" ]] || { echo "error: $1 is missing" >&2; exit 1; }
  for m in "$1"/*.yaml; do
    printf -- '---\n' >>"$2"
    cat "$m" >>"$2"
  done
}

# Mêmes motifs que le générateur git files de l'ApplicationSet.
shopt -s nullglob
for spec in "${PLATFORM}"/addons/*/addon.yaml "${PLATFORM}"/addons/*/addon."${profile}".yaml; do
  dir="$(dirname "$spec")"
  name="$(yq '.name' "$spec")"
  namespace="$(yq '.namespace' "$spec")"
  repo="$(yq '.chart.repoURL' "$spec")"
  chart="$(yq '.chart.name' "$spec")"
  version="$(yq '.chart.version' "$spec")"

  if [[ "$repo" == http* ]]; then
    source=(--repo "$repo" "$chart")
  else
    source=("oci://${repo}/${chart}") # dépôt OCI déclaré sans préfixe dans Argo CD
  fi

  values=(-f "${dir}/values.yaml")
  [[ -f "${dir}/values-${profile}.yaml" ]] && values+=(-f "${dir}/values-${profile}.yaml")
  [[ -f "${PLATFORM}/clusters/${cluster}/${name}.yaml" ]] && values+=(-f "${PLATFORM}/clusters/${cluster}/${name}.yaml")

  echo "==> ${name} ${version} (${cluster}/${profile}): ${values[*]#"${ROOT}/"}" >&2
  helm template "$name" "${source[@]}" --version "$version" --namespace "$namespace" \
    --include-crds "${values[@]}" >"${out}/${name}.yaml"

  if [[ "$(yq '.commonManifests // false' "$spec")" == "true" ]]; then
    append_manifests "${dir}/manifests/common" "${out}/${name}.yaml"
  fi
  if [[ "$(yq '.manifests' "$spec")" == "true" ]]; then
    append_manifests "${dir}/manifests/${profile}" "${out}/${name}.yaml"
  fi
  if [[ "$(yq '.clusterManifests // false' "$spec")" == "true" ]]; then
    append_manifests "${PLATFORM}/clusters/${cluster}/manifests/${name}" "${out}/${name}.yaml"
  fi
done
