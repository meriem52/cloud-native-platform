# Feuille de route

Chaque ligne est un incrément livrable en une journée : un commit (ou une petite série de commits) qui
apporte une capacité réelle, testée et documentée. Une case cochée signifie que l'incrément est sur `main`
et que la CI est verte.

Légende des phases : **P0** fondations · **P1** microservices · **P2** conteneurs & CI · **P3** Kubernetes local ·
**P4** infrastructure AWS (Terraform) · **P5** GitOps · **P6** observabilité · **P7** sécurité & supply chain ·
**P8** fiabilité & delivery progressif · **P9** plateforme développeur & FinOps.

## P0 — Fondations

- [x] J01 — Squelette du monorepo, conventions, ADR 0001, feuille de route, CI d'hygiène (yamllint, markdownlint, actionlint, gitleaks), pre-commit
- [x] J02 — Conventional Commits : commitlint en CI, release-please pour le CHANGELOG et le versionnage sémantique par service

## P1 — Microservices (domaine : plateforme de commandes « ShopFlow »)

- [x] J03 — Service `catalog` (Go) : API REST produits, healthchecks `/healthz` `/readyz`, config 12-factor, tests unitaires
- [x] J04 — Service `orders` (Go) : création/lecture de commandes, validation, tests table-driven, contrat OpenAPI
- [x] J05 — Service `inventory` (Python FastAPI) : réservation de stock, tests pytest, typage mypy
- [x] J06 — Persistance PostgreSQL pour `orders` (migrations golang-migrate, repository pattern, tests d'intégration testcontainers)
- [x] J07 — Messagerie asynchrone NATS JetStream : événement `OrderCreated` publié par `orders`, consommé par `inventory`
- [x] J07b — Transactional outbox dans `orders` et saga : statut de commande mis à jour par `inventory.reserved/rejected`
- [x] J08 — `gateway` : reverse proxy Go avec rate limiting, timeouts, propagation de `X-Request-ID`
- [x] J09 — Dockerfiles multi-stage distroless/non-root pour chaque service, `.dockerignore`, hadolint

## P2 — Conteneurs & CI/CD

- [x] J10 — `docker compose` de dev local complet (services + Postgres + NATS) et tests end-to-end smoke
- [x] J10b — Jenkins : `Jenkinsfile` déclaratif multibranche, contrôleur as code (JCasC, plugins déclarés), pipeline validé en CI
- [x] J11 — CI GitHub Actions par service avec détection des chemins modifiés (matrice dynamique), cache Go/pip
- [x] J12 — Lint & qualité : golangci-lint, ruff, couverture de tests publiée en artefact
- [x] J13 — Build & push des images vers GHCR avec tags SemVer + SHA, buildx multi-arch (amd64/arm64)
- [x] J14 — Workflows réutilisables (`workflow_call`) et composite actions internes pour factoriser la CI

## P3 — Kubernetes local

- [x] J15 — Cluster `kind` scriptable (Makefile) avec ingress-nginx et registre local
- [x] J16 — Chart Helm générique `microservice` (Deployment, Service, HPA, PDB, ServiceAccount, probes, securityContext)
- [x] J17 — Values par service et par environnement (dev/staging/prod), `helm lint` + `helm unittest` en CI
- [x] J18 — Validation des manifests : kubeconform + kube-score en CI
- [x] J19 — Boucle de dev interne avec Tilt (live reload sur kind)
- [x] J19b — Jenkins sur kind via le chart Helm officiel, JCasC en ConfigMap, agents Kubernetes éphémères (pod templates par langage)

## P4 — Infrastructure AWS avec Terraform

- [x] J20 — Bootstrap du backend Terraform (S3 + verrou natif S3, KMS), structure `modules/` vs `envs/`
- [x] J21 — Module `network` : VPC multi-AZ, sous-réseaux publics/privés, NAT, VPC endpoints
- [x] J22 — Module `eks` : cluster EKS, managed node groups + Karpenter, add-ons, accès via EKS Access Entries
- [x] J23 — Module `data` : RDS PostgreSQL (Multi-AZ, chiffrement, Performance Insights), Secrets Manager
- [x] J24 — Pod Identity / IRSA pour les services, politiques IAM au moindre privilège
- [x] J25 — CI Terraform : fmt, validate, tflint, Checkov, `plan` commenté sur les PR via OIDC GitHub → AWS (sans clés)
- [x] J26 — Infracost sur les PR Terraform et tests de modules avec `terraform test`

## P5 — GitOps

- [x] J27 — Bootstrap Argo CD (Helm) et pattern app-of-apps
- [x] J28 — ApplicationSets par environnement et par service, sync waves et hooks
- [x] J29 — Promotion d'images automatisée (Argo CD Image Updater ou PR de promotion via CI)
- [x] J29b — Jenkins shared library (étapes réutilisables build/scan/promote) et pipeline de promotion GitOps déclenché par tag
- [x] J30 — Add-ons plateforme gérés en GitOps : cert-manager, external-dns, metrics-server (profil local)
- [x] J30b — Contrôleur d'entrée en GitOps : migration d'ingress-nginx (retiré en mars 2026) vers Gateway API, kind et Tilt compris
- [x] J30c — Profil `aws` des add-ons : rôles Pod Identity Terraform pour external-dns et cert-manager (DNS-01 Route53), émetteurs Let's Encrypt
- [x] J30d — Exposition sur EKS : `Gateway` HTTPS (wildcard Let's Encrypt), AWS Load Balancer Controller (NLB en cibles IP), add-ons par profil
- [x] J30e — Cluster `aws-dev` dans Argo CD (Secret de cluster, rôle IAM, Access Entry EKS), routes en HTTPS et redirection HTTP
- [x] J30f — Nœuds applicatifs sur EKS : contrôleur Karpenter en add-on du profil `aws` (rôle Pod Identity, `EC2NodeClass`, `NodePool`)
- [x] J30g — NATS JetStream en GitOps sur `aws-dev` (chart officiel, StatefulSet persistant, namespace `shopflow-data`)

## P6 — Observabilité

- [x] J31 — Instrumentation OpenTelemetry des services (traces, métriques, logs corrélés)
- [x] J32 — OpenTelemetry Collector (agent DaemonSet + gateway), pipelines et sampling tail-based
- [x] J33 — kube-prometheus-stack : Prometheus, Alertmanager, ServiceMonitors des services
- [x] J34 — Grafana : dashboards as code (RED par service, USE par nœud), provisioning GitOps
- [x] J35 — Loki (logs) et Tempo (traces) avec corrélation logs ↔ traces ↔ métriques (exemplars)
- [x] J36 — SLO as code avec Sloth : SLO de disponibilité et latence, alertes multi-burn-rate
- [x] J37 — Runbooks liés aux alertes et routage Alertmanager

## P7 — Sécurité & supply chain

- [x] J38 — Scan des images et IaC avec Trivy en CI (SARIF dans GitHub Security)
- [x] J39 — SBOM (Syft, CycloneDX) et signature des images avec Cosign keyless (OIDC)
- [x] J40 — Attestations de provenance SLSA niveau 3 (slsa-github-generator)
- [x] J41 — Policy-as-code Kyverno : images signées obligatoires, non-root, limites de ressources, registres autorisés
- [x] J42 — Tests de politiques (Kyverno CLI) et conftest/OPA sur Terraform en CI
- [x] J43 — External Secrets Operator branché sur AWS Secrets Manager
- [x] J44 — NetworkPolicies zero-trust par défaut et Pod Security Standards `restricted`
- [x] J45 — Détection runtime avec Falco et règles personnalisées
- [x] J45b — Durcissement Jenkins : RBAC (matrix auth), credentials via External Secrets, agents sans privilèges
  (BuildKit rootless), sauvegarde de `JENKINS_HOME`
- [x] J46 — Dependabot/Renovate, OpenSSF Scorecard et durcissement des workflows (permissions minimales, actions épinglées par SHA)

## P8 — Fiabilité & delivery progressif

- [x] J47 — Argo Rollouts : déploiement canary piloté par l'analyse Prometheus
- [x] J48 — Tests de charge k6 en CI avec seuils liés aux SLO
- [x] J49 — Chaos engineering avec Chaos Mesh (pannes de pods, latence réseau) et expériences documentées
- [x] J50 — Sauvegarde et restauration avec Velero, plan de reprise documenté (RPO/RTO)
- [x] J51 — Autoscaling avancé : KEDA sur la file NATS, Karpenter consolidation
- [x] J52 — Environnements éphémères de preview par PR (namespace + Argo CD ApplicationSet PR generator)

## P9 — Plateforme développeur & FinOps

- [x] J53 — Catalogue Backstage : `catalog-info.yaml` pour chaque service, TechDocs
- [x] J54 — Template de scaffolding (golden path) pour créer un nouveau microservice
- [x] J55 — Crossplane : provisionnement self-service d'une base de données via une Claim Kubernetes
- [x] J56 — FinOps : OpenCost, labels de coûts, dashboard coût par équipe/service
- [x] J57 — Multi-cluster : cluster de staging enregistré dans Argo CD, promotion inter-environnements
- [x] J58 — Documentation d'architecture finale (C4, ADR consolidés), guide de démonstration
- [ ] J58b — Captures et vidéo de démonstration (à enregistrer depuis un cluster réel)

## P10 — Données et interface

- [x] J59 — Service `analytics` : projection du stream ORDERS dans DuckDB, API d'indicateurs (ADR 0027)
- [x] J60 — Console web React et TanStack Query, servie par le Gateway sur la même origine (ADR 0028)
