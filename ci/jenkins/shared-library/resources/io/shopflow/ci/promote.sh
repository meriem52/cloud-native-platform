#!/usr/bin/env bash
# Promotion GitOps par pull request, appelée par l'étape shopflowPromote de la bibliothèque
# partagée Jenkins (ci/jenkins/shared-library). Autonome : clone la branche de base dans un
# répertoire de travail, met à jour les valeurs Helm avec tools/promote/promote.py, pousse une
# branche de promotion déterministe et ouvre (ou retrouve) la pull request.
#
# Entrées (variables d'environnement) :
#   PROMOTE_ENV, PROMOTE_TAG, PROMOTE_SERVICES (séparés par des espaces), PROMOTE_BRANCH, PROMOTE_TITLE
#   GIT_REMOTE              dépôt GitOps à cloner et où pousser
#   BASE_BRANCH             branche cible (défaut : main)
#   OPEN_PR                 true pour ouvrir la pull request (défaut : true)
#   GITHUB_API, GITHUB_REPOSITORY   API GitHub et « owner/repo » (si OPEN_PR=true)
#   GIT_USERNAME, GIT_PASSWORD      identifiants Git/API (optionnels, jamais écrits sur disque)
#   IMAGE_REGISTRY, IMAGE_NAME_PREFIX  si définis, attend que chaque image <prefix><service>:<tag>
#                                      existe dans le registre (API OCI distribution)
#   IMAGE_WAIT_SECONDS      délai d'attente maximal des images (défaut : 600)
#   WORK_DIR, RESULT_FILE   répertoire de travail et fichier de résultat (clé=valeur)
set -euo pipefail

: "${PROMOTE_ENV:?}" "${PROMOTE_TAG:?}" "${PROMOTE_SERVICES:?}" "${PROMOTE_BRANCH:?}" "${PROMOTE_TITLE:?}"
: "${GIT_REMOTE:?}" "${WORK_DIR:?}" "${RESULT_FILE:?}"
BASE_BRANCH="${BASE_BRANCH:-main}"
OPEN_PR="${OPEN_PR:-true}"
GITHUB_API="${GITHUB_API:-https://api.github.com}"
IMAGE_WAIT_SECONDS="${IMAGE_WAIT_SECONDS:-600}"
GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-shopflow-ci}"
GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-shopflow-ci@users.noreply.github.com}"
export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

log() { printf '[promote] %s\n' "$*" >&2; }

# Git avec identifiants fournis par un helper lisant l'environnement : le jeton n'apparaît ni
# dans l'URL, ni dans .git/config, ni dans les logs.
git_auth() {
  if [ -n "${GIT_PASSWORD:-}" ]; then
    # shellcheck disable=SC2016
    git -c credential.helper= \
      -c 'credential.helper=!f() { echo "username=${GIT_USERNAME:-x-access-token}"; echo "password=${GIT_PASSWORD}"; }; f' "$@"
  else
    git "$@"
  fi
}

registry_has_image() {
  local name="$1" tag="$2" token code
  token="$(curl -fsS "${IMAGE_REGISTRY}/token?scope=repository:${name}:pull" 2>/dev/null \
    | python3 -c 'import json, sys; print(json.load(sys.stdin).get("token", ""))' 2>/dev/null || true)"
  code="$(curl -s -o /dev/null -w '%{http_code}' -I \
    -H "Authorization: Bearer ${token}" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
    "${IMAGE_REGISTRY}/v2/${name}/manifests/${tag}" || true)"
  [ "$code" = 200 ]
}

wait_for_images() {
  local deadline=$((SECONDS + IMAGE_WAIT_SECONDS)) service name
  for service in $PROMOTE_SERVICES; do
    name="${IMAGE_NAME_PREFIX}${service}"
    until registry_has_image "$name" "$PROMOTE_TAG"; do
      if [ "$SECONDS" -ge "$deadline" ]; then
        log "image ${name}:${PROMOTE_TAG} introuvable dans ${IMAGE_REGISTRY} après ${IMAGE_WAIT_SECONDS}s"
        return 1
      fi
      log "en attente de ${name}:${PROMOTE_TAG}…"
      sleep 15
    done
    log "image présente : ${name}:${PROMOTE_TAG}"
  done
}

# POST /pulls ; si la PR existe déjà (422), on la retrouve par sa branche.
open_pull_request() {
  local payload response code owner
  payload="$(python3 - "$WORK_DIR/summary.md" <<'PY'
import json, os, sys
summary = open(sys.argv[1], encoding="utf-8").read()
body = (
    f"Promotion de `{os.environ['PROMOTE_SERVICES']}` vers **{os.environ['PROMOTE_ENV']}** "
    f"avec l'image `{os.environ['PROMOTE_TAG']}`.\n\n{summary}\n"
    "Ouverte par le pipeline Jenkins de promotion (bibliothèque partagée `shopflow`).\n"
)
print(json.dumps({
    "title": os.environ["PROMOTE_TITLE"],
    "head": os.environ["PROMOTE_BRANCH"],
    "base": os.environ.get("BASE_BRANCH", "main"),
    "body": body,
    "maintainer_can_modify": True,
}))
PY
)"
  response="$WORK_DIR/pr.json"
  code="$(curl -sS -o "$response" -w '%{http_code}' -X POST \
    -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' \
    -H "Authorization: Bearer ${GIT_PASSWORD:-}" \
    --data "$payload" "${GITHUB_API}/repos/${GITHUB_REPOSITORY}/pulls")"
  case "$code" in
    201) ;;
    422)
      owner="${GITHUB_REPOSITORY%%/*}"
      code="$(curl -sS -o "$response" -w '%{http_code}' \
        -H 'Accept: application/vnd.github+json' -H "Authorization: Bearer ${GIT_PASSWORD:-}" \
        "${GITHUB_API}/repos/${GITHUB_REPOSITORY}/pulls?state=open&head=${owner}:${PROMOTE_BRANCH}")"
      [ "$code" = 200 ] || { log "recherche de la PR existante : HTTP ${code}"; cat "$response" >&2; return 1; }
      python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); sys.exit(0 if d else 1)' "$response" \
        || { log "PR refusée (422) et aucune PR ouverte pour ${PROMOTE_BRANCH}"; return 1; }
      ;;
    *) log "création de la PR : HTTP ${code}"; cat "$response" >&2; return 1 ;;
  esac
  python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print((d[0] if isinstance(d, list) else d)["html_url"])' "$response"
}

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"
: > "$RESULT_FILE"

if [ -n "${IMAGE_REGISTRY:-}" ]; then
  : "${IMAGE_NAME_PREFIX:?IMAGE_NAME_PREFIX requis avec IMAGE_REGISTRY}"
  wait_for_images
fi

log "clone de ${BASE_BRANCH}"
git_auth clone --quiet --depth 1 --branch "$BASE_BRANCH" "$GIT_REMOTE" "$WORK_DIR/repo"
cd "$WORK_DIR/repo"
git checkout --quiet -B "$PROMOTE_BRANCH"

python3 -m venv "$WORK_DIR/venv"
"$WORK_DIR/venv/bin/pip" install --quiet --disable-pip-version-check -r tools/promote/requirements.txt
# shellcheck disable=SC2086 # liste de services volontairement découpée
"$WORK_DIR/venv/bin/python" tools/promote/promote.py --summary-file "$WORK_DIR/summary.md" \
  set-tag --env "$PROMOTE_ENV" --tag "$PROMOTE_TAG" $PROMOTE_SERVICES

if git diff --quiet; then
  log "déjà promu : ${PROMOTE_ENV} utilise ${PROMOTE_TAG} pour ${PROMOTE_SERVICES}"
  printf 'changed=false\nbranch=\npull_request=\n' > "$RESULT_FILE"
  exit 0
fi

git add -A deploy/helm/values
git commit --quiet -m "$PROMOTE_TITLE" -m "$(cat "$WORK_DIR/summary.md")"
# Branche possédée par le pipeline : une relance la réécrit à partir de la base à jour.
git_auth push --quiet --force origin "HEAD:refs/heads/${PROMOTE_BRANCH}"
log "branche poussée : ${PROMOTE_BRANCH}"

url=""
if [ "$OPEN_PR" = true ]; then
  : "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY requis avec OPEN_PR=true}"
  url="$(open_pull_request)"
  log "pull request : ${url}"
fi
printf 'changed=true\nbranch=%s\npull_request=%s\n' "$PROMOTE_BRANCH" "$url" > "$RESULT_FILE"
