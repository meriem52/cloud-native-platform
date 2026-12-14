#!/usr/bin/env bash
# Tests d'intégration de resources/io/shopflow/ci/promote.sh : vrai dépôt Git (bare), vrai
# promote.py, faux GitHub et faux registre locaux. Aucun accès réseau hormis l'index pip.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../../../.." && pwd)"
SCRIPT="$HERE/../../resources/io/shopflow/ci/promote.sh"
TMP="$(mktemp -d)"
PORT="${FAKE_PORT:-18765}"
trap 'kill "${SERVER_PID:-0}" 2>/dev/null || true; rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok - $*"; }

# Dépôt GitOps de test : outil de promotion et valeurs Helm de main.
mkdir -p "$TMP/seed/deploy/helm" "$TMP/seed/tools" "$TMP/state"
cp -r "$REPO_ROOT/deploy/helm/values" "$TMP/seed/deploy/helm/"
cp -r "$REPO_ROOT/tools/promote" "$TMP/seed/tools/"
git -C "$TMP/seed" init --quiet -b main
git -C "$TMP/seed" -c user.name=test -c user.email=test@example.com add -A
git -C "$TMP/seed" -c user.name=test -c user.email=test@example.com commit --quiet -m seed
git clone --quiet --bare "$TMP/seed" "$TMP/remote.git"

echo "test/shopflow-orders:1.4.0" > "$TMP/state/images"
python3 "$HERE/fake_services.py" "$PORT" "$TMP/state" &
SERVER_PID=$!
for _ in $(seq 1 50); do curl -fs "http://127.0.0.1:${PORT}/token" >/dev/null && break; sleep 0.1; done

run_promote() {
  env PROMOTE_ENV=prod PROMOTE_TAG="$1" PROMOTE_SERVICES="$2" \
    PROMOTE_BRANCH="promote/prod-${2// /-}-$1" PROMOTE_TITLE="chore(release): promote $2 $1 to prod" \
    GIT_REMOTE="file://$TMP/remote.git" WORK_DIR="$TMP/work" RESULT_FILE="$TMP/result.env" \
    GITHUB_API="http://127.0.0.1:${PORT}" GITHUB_REPOSITORY=acme/shopflow \
    GIT_USERNAME=x-access-token GIT_PASSWORD=s3cr3t-token \
    IMAGE_REGISTRY="http://127.0.0.1:${PORT}" IMAGE_NAME_PREFIX=test/shopflow- IMAGE_WAIT_SECONDS=0 \
    "${@:3}" bash "$SCRIPT"
}
result() { grep "^$1=" "$TMP/result.env" | cut -d= -f2-; }

# 1. Promotion nominale : branche poussée, valeurs prod modifiées, PR ouverte.
run_promote 1.4.0 orders
[ "$(result changed)" = true ] || fail "changed attendu à true"
[ "$(result pull_request)" = https://github.test/pull/1 ] || fail "URL de PR inattendue : $(result pull_request)"
git -C "$TMP/remote.git" show promote/prod-orders-1.4.0:deploy/helm/values/orders/values-prod.yaml > "$TMP/prod.yaml"
grep -q 'tag: 1.4.0' "$TMP/prod.yaml" || fail "tag absent des valeurs prod"
grep -q 'maxReplicas: 12' "$TMP/prod.yaml" || fail "valeurs existantes perdues"
[ "$(git -C "$TMP/remote.git" log -1 --format=%s promote/prod-orders-1.4.0)" = "chore(release): promote orders 1.4.0 to prod" ] \
  || fail "message de commit inattendu"
[ "$(git -C "$TMP/remote.git" rev-parse main)" = "$(git -C "$TMP/seed" rev-parse HEAD)" ] || fail "main ne doit jamais être modifiée"
python3 - "$TMP/state/requests.jsonl" <<'PY' || fail "requête de création de PR inattendue"
import json, sys
posts = [json.loads(l) for l in open(sys.argv[1]) if '"POST"' in l]
assert len(posts) == 1, posts
body = json.loads(posts[0]["body"])
assert posts[0]["path"] == "/repos/acme/shopflow/pulls"
assert posts[0]["authorization"] == "Bearer s3cr3t-token"
assert body["head"] == "promote/prod-orders-1.4.0" and body["base"] == "main", body
assert body["title"] == "chore(release): promote orders 1.4.0 to prod"
assert "| orders | prod | `(défaut du chart)` | `1.4.0` |" in body["body"], body["body"]
PY
if grep -rq s3cr3t-token "$TMP/work/repo/.git" "$TMP/remote.git"; then fail "jeton écrit sur disque"; fi
pass "promotion nominale"

# 2. Relance (idempotence) : même branche, PR existante retrouvée au lieu d'un doublon.
run_promote 1.4.0 orders
[ "$(result pull_request)" = https://github.test/pull/1 ] || fail "la relance doit retrouver la PR existante"
[ "$(grep -c '"POST"' "$TMP/state/requests.jsonl")" = 2 ] || fail "deux tentatives de création attendues"
pass "relance idempotente"

# 3. Déjà promu sur main : aucun commit, aucune PR.
git -C "$TMP/seed" fetch --quiet "$TMP/remote.git" promote/prod-orders-1.4.0
git -C "$TMP/seed" push --quiet "$TMP/remote.git" FETCH_HEAD:refs/heads/main
posts_before="$(grep -c '"POST"' "$TMP/state/requests.jsonl")"
run_promote 1.4.0 orders
[ "$(result changed)" = false ] || fail "aucun changement attendu"
[ "$(grep -c '"POST"' "$TMP/state/requests.jsonl")" = "$posts_before" ] || fail "aucune PR attendue"
pass "promotion déjà appliquée"

# 4. Image absente du registre : échec avant toute écriture.
if run_promote 9.9.9 orders 2>/dev/null; then fail "image absente : échec attendu"; fi
git -C "$TMP/remote.git" rev-parse --verify --quiet promote/prod-orders-9.9.9 >/dev/null && fail "aucune branche attendue"
pass "image absente refusée"

# 5. Tag mutable : refusé par promote.py, rien n'est poussé.
echo "test/shopflow-orders:latest" >> "$TMP/state/images"
if run_promote latest orders 2>/dev/null; then fail "tag mutable : échec attendu"; fi
git -C "$TMP/remote.git" rev-parse --verify --quiet promote/prod-orders-latest >/dev/null && fail "aucune branche attendue"
pass "tag mutable refusé"

# 6. Sans registre ni PR (mode utilisé par le selftest Jenkins) : branche poussée seulement.
run_promote 2.0.0 "catalog orders" env -u IMAGE_REGISTRY OPEN_PR=false
[ "$(result changed)" = true ] || fail "changement attendu"
[ -z "$(result pull_request)" ] || fail "aucune PR attendue"
for svc in catalog orders; do
  git -C "$TMP/remote.git" show "promote/prod-catalog-orders-2.0.0:deploy/helm/values/${svc}/values-prod.yaml" \
    | grep -q 'tag: 2.0.0' || fail "${svc} non promu"
done
pass "plusieurs services, sans PR"
echo "Tous les tests de promote.sh passent."
