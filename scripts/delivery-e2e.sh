#!/usr/bin/env bash
# Vérifications sur kind des add-ons de livraison, de résilience et de libre-service (J47, J49, J51,
# J55), à partir des objets rendus par le chart microservice :
#   1. Argo Rollouts : le Rollout du chart reprend un Deployment (workloadRef), le réduit à zéro, puis
#      déroule un canary avec analyse Prometheus jusqu'à la nouvelle version ;
#   2. KEDA : le ScaledObject du chart est accepté et crée son HPA ;
#   3. Chaos Mesh : un PodChaos tue un pod d'un namespace annoté, et seulement là ;
#   4. Crossplane : l'API PostgreSQLInstance est publiée et valide les demandes (sans fournisseur AWS).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHART="${ROOT}/deploy/helm/microservice"
AGNHOST=registry.k8s.io/e2e-test-images/agnhost:2.53

# Deployment minimal aux labels du chart (release canary, service demo), servi par agnhost.
demo_deployment() {
  local ns=$1 replicas=$2 version=$3
  kubectl apply -f - <<YAML
apiVersion: apps/v1
kind: Deployment
metadata: {name: canary-demo, namespace: ${ns}}
spec:
  replicas: ${replicas}
  selector:
    matchLabels: {app.kubernetes.io/name: demo, app.kubernetes.io/instance: canary}
  template:
    metadata:
      labels: {app.kubernetes.io/name: demo, app.kubernetes.io/instance: canary}
    spec:
      containers:
        - name: app
          image: ${AGNHOST}
          args: [netexec, --http-port=8080]
          env: [{name: DEMO_VERSION, value: "${version}"}]
          readinessProbe: {tcpSocket: {port: 8080}, periodSeconds: 2}
          # Requête CPU obligatoire : le webhook KEDA refuse un déclencheur cpu sans elle.
          resources:
            requests: {cpu: 10m, memory: 32Mi}
            limits: {memory: 64Mi}
YAML
}

render() {
  helm template canary "$CHART" --kube-version 1.33 --set nameOverride=demo --set image.tag=e2e "$@"
}

rollout_field() { kubectl -n shopflow-canary-smoke get rollout canary-demo -o jsonpath="$1"; }

wait_rollout_healthy() {
  for _ in $(seq 1 60); do
    [[ "$(rollout_field '{.status.phase}')" == Healthy ]] && return 0
    sleep 5
  done
  kubectl -n shopflow-canary-smoke get rollout canary-demo -o yaml
  return 1
}

echo "==> Argo Rollouts : canary avec analyse"
kubectl -n argo-rollouts rollout status deploy/argo-rollouts --timeout=5m
kubectl create namespace shopflow-canary-smoke
demo_deployment shopflow-canary-smoke 2 v1
kubectl -n shopflow-canary-smoke rollout status deploy/canary-demo --timeout=3m
render --set rollout.enabled=true --set replicaCount=2 --set rollout.analysis.interval=10s \
  --set 'rollout.steps[0].setWeight=50' --set 'rollout.steps[1].pause.duration=20s' \
  --show-only templates/rollout.yaml | kubectl -n shopflow-canary-smoke apply -f -
wait_rollout_healthy
# workloadRef, scaleDown progressively : le Deployment ne garde aucun réplica une fois le Rollout sain.
for _ in $(seq 1 24); do
  [[ "$(kubectl -n shopflow-canary-smoke get deploy canary-demo -o jsonpath='{.spec.replicas}')" == 0 ]] && break
  sleep 5
done
test "$(kubectl -n shopflow-canary-smoke get deploy canary-demo -o jsonpath='{.spec.replicas}')" = 0
first="$(rollout_field '{.status.stableRS}')"
# Nouvelle version : le gabarit du Deployment référencé change, le Rollout lance un canary.
kubectl -n shopflow-canary-smoke set env deploy/canary-demo DEMO_VERSION=v2
for _ in $(seq 1 24); do
  [[ "$(rollout_field '{.status.currentPodHash}')" != "$first" ]] && break
  sleep 5
done
wait_rollout_healthy
test "$(rollout_field '{.status.stableRS}')" != "$first"
run="$(kubectl -n shopflow-canary-smoke get analysisruns -o name | head -1)"
test -n "$run"
phase="$(kubectl -n shopflow-canary-smoke get "$run" -o jsonpath='{.status.phase}')"
echo "analyse ${run} : ${phase}"
[[ "$phase" == Successful ]]
echo "ok: canary promu après analyse (${first} -> $(rollout_field '{.status.stableRS}'))"

echo "==> KEDA : ScaledObject du chart"
kubectl -n keda rollout status deploy/keda-operator --timeout=5m
kubectl -n keda rollout status deploy/keda-operator-metrics-apiserver --timeout=5m
render --set keda.enabled=true --set keda.minReplicas=1 --set keda.maxReplicas=3 \
  --show-only templates/scaledobject.yaml | kubectl -n shopflow-canary-smoke apply -f -
kubectl -n shopflow-canary-smoke wait scaledobject/canary-demo --for=condition=Ready --timeout=3m
kubectl -n shopflow-canary-smoke get hpa keda-hpa-canary-demo
echo "ok: ScaledObject prêt, HPA keda-hpa-canary-demo créé"

echo "==> Chaos Mesh : pod-kill limité aux namespaces annotés"
kubectl -n chaos-mesh rollout status deploy/chaos-controller-manager --timeout=5m
kubectl -n chaos-mesh rollout status daemonset/chaos-daemon --timeout=5m
for ns in shopflow-chaos-on shopflow-chaos-off; do
  kubectl create namespace "$ns"
  demo_deployment "$ns" 1 v1
done
kubectl annotate namespace shopflow-chaos-on chaos-mesh.org/inject=enabled
for ns in shopflow-chaos-on shopflow-chaos-off; do
  kubectl -n "$ns" rollout status deploy/canary-demo --timeout=3m
done
uid() { kubectl -n "$1" get pods -l app.kubernetes.io/name=demo -o jsonpath='{.items[0].metadata.uid}'; }
on_before="$(uid shopflow-chaos-on)"
off_before="$(uid shopflow-chaos-off)"
for ns in shopflow-chaos-on shopflow-chaos-off; do
  kubectl apply -f - <<YAML
apiVersion: chaos-mesh.org/v1alpha1
kind: PodChaos
metadata: {name: kill-demo, namespace: ${ns}}
spec:
  action: pod-kill
  mode: one
  gracePeriod: 0
  selector:
    namespaces: [${ns}]
    labelSelectors: {app.kubernetes.io/name: demo}
YAML
done
for _ in $(seq 1 24); do
  [[ "$(uid shopflow-chaos-on 2>/dev/null)" != "$on_before" ]] && break
  sleep 5
done
test "$(uid shopflow-chaos-on)" != "$on_before"
sleep 15
test "$(uid shopflow-chaos-off)" = "$off_before"
echo "ok: pod tué dans le namespace annoté, intact ailleurs"

# Les expériences de journée de chaos (deploy/chaos) sont acceptées par l'API (schémas des CRD).
kubectl create namespace shopflow-dev --dry-run=client -o yaml | kubectl apply -f -
kubectl apply --dry-run=server -f "${ROOT}/deploy/chaos/"
echo "ok: expériences deploy/chaos valides"

echo "==> Crossplane : API PostgreSQLInstance en libre-service"
# Add-on propre au profil aws : le cœur, à la version épinglée, et l'API sont installés ici directement.
addon="${ROOT}/deploy/platform/addons/crossplane"
helm upgrade --install crossplane "$(yq '.chart.name' "${addon}/addon.aws.yaml")" \
  --repo "$(yq '.chart.repoURL' "${addon}/addon.aws.yaml")" --version "$(yq '.chart.version' "${addon}/addon.aws.yaml")" \
  --namespace crossplane-system --create-namespace -f "${addon}/values.yaml" --wait --timeout 5m
kubectl wait crd/compositeresourcedefinitions.apiextensions.crossplane.io --for=condition=Established --timeout=5m
kubectl apply -f "${addon}/manifests/common/"
kubectl wait xrd/postgresqlinstances.platform.shopflow.io --for=condition=Established --timeout=5m
kubectl apply --dry-run=server -f "${ROOT}/deploy/crossplane/examples/"
# Un gabarit hors catalogue est refusé par le schéma de l'XRD.
if sed 's/size: small/size: huge/' "${ROOT}/deploy/crossplane/examples/reporting-db.yaml" \
    | kubectl apply --dry-run=server -f - 2>/dev/null; then
  echo "gabarit « huge » accepté à tort" >&2; exit 1
fi
echo "ok: PostgreSQLInstance publiée, demandes validées par le schéma"
