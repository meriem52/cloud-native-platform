# Guide de démonstration (20 minutes)

Parcours pour présenter ShopFlow en entretien ou en revue, sur un poste avec Docker, kind, Helm,
kubectl et k6. Chaque étape cite le fichier à montrer et la commande à lancer.

## 1. Le produit en 2 minutes — `compose.yaml`

```bash
make up && make smoke
```

Montrer la saga dans les journaux : commande créée, `OrderCreated` publié via l'outbox, stock réservé par
inventory, commande confirmée.

Puis la console (`services/web`, React et TanStack Query) :

```bash
cd services/web && npm ci && npm run dev   # http://localhost:5173, /api relayé vers le gateway
```

Passer une commande depuis le catalogue : la synthèse affiche « en attente », puis TanStack Query relit
toutes les deux secondes jusqu'à la confirmation par la saga ; le chiffre d'affaires et les meilleures
ventes viennent du service analytics, qui rejoue le stream ORDERS dans DuckDB (ADR 0027 et 0028).

## 2. Qualité et sécurité de la chaîne — `.github/workflows/`

- Une PR déclenche : tests Go et Python, lint, `helm unittest`, kubeconform, kube-score, politiques
  Kyverno et conftest, Trivy, test de charge k6 avec seuils SLO, e2e sur kind.
- Sur `main` : image multi-arch signée (Cosign keyless), SBOM CycloneDX attesté, provenance SLSA 3.

```bash
cosign verify ghcr.io/meriem52/shopflow-orders:main \
  --certificate-identity-regexp 'https://github.com/meriem52/cloud-native-platform/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## 3. GitOps sur kind — `deploy/argocd/`

```bash
make kind-up && ./scripts/argocd-up.sh
kubectl -n argocd get applications
```

Montrer l'app-of-apps, les ApplicationSets (add-ons par profil, services par environnement, previews par
PR) et la promotion par PR (`tools/promote`, dev → staging → prod).

## 4. Observabilité — Grafana

Tableaux « ShopFlow — services (RED et SLO) », « nœuds (USE) » et « coûts (FinOps) ». Depuis une latence
p95, suivre un exemplar vers la trace Tempo, puis les logs Loki de la même requête (`trace_id`). Montrer
les règles SLO générées par Sloth et les alertes multi-fenêtres (`deploy/observability/slos`).

## 5. Livraison progressive — `deploy/helm/microservice/templates/rollout.yaml`

```bash
kubectl argo rollouts get rollout orders -n shopflow-prod --watch
```

Canary 20/50/80 %, analyse Prometheus sur les seuls pods canary ; une version qui dégrade le taux de
succès est annulée seule ([runbook](runbooks/canary.md)).

## 6. Résilience — `deploy/chaos/`

```bash
./scripts/chaos-gameday.sh pod-kill-orders
```

k6 tourne pendant l'expérience ; le verdict est celui des seuils SLO ([protocole](chaos/experiments.md)).
Sauvegarde et reprise : [Velero, RPO et RTO](runbooks/velero.md).

## 7. Sécurité à l'exécution

Pod refusé par Kyverno (image non signée, root), NetworkPolicy « default deny », Falco qui détecte un
shell dans un conteneur ([runbook](runbooks/falco.md)).

## 8. Plateforme interne

- Backstage : `catalog-info.yaml` (système, équipes, API, dépendances), TechDocs de chaque service.
- Golden path : `templates/golden-path`, testé en CI par `scripts/golden-path-test.sh`.
- Base en libre-service : `deploy/crossplane/examples/reporting-db.yaml` (Crossplane, RDS).
- FinOps : OpenCost et coût par équipe (`shopflow.io/team`).

## Ce qui n'est pas démontrable sans compte AWS

EKS, RDS, Karpenter, Velero (S3, EBS), External Secrets sur Secrets Manager, Crossplane RDS et les
politiques réseau du VPC CNI sont décrits, rendus et validés en CI (Terraform validate et tests, rendu
des add-ons du profil `aws`), mais n'ont pas été appliqués sur un compte réel.
