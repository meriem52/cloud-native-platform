# ShopFlow — Cloud-Native Platform

[![Repo hygiene](https://github.com/meriem52/cloud-native-platform/actions/workflows/repo-hygiene.yml/badge.svg)](https://github.com/meriem52/cloud-native-platform/actions/workflows/repo-hygiene.yml)
![License](https://img.shields.io/badge/license-MIT-blue)

Plateforme cloud-native de bout en bout, construite comme on le ferait en production : des microservices
d'exemple (une plateforme de commandes, « ShopFlow ») déployés sur Kubernetes (AWS EKS), une infrastructure
entièrement décrite en Terraform, une livraison GitOps avec Argo CD, une observabilité unifiée
OpenTelemetry, et une chaîne d'approvisionnement logicielle sécurisée (SBOM, signature, policy-as-code).

Le projet a été construit par incréments quotidiens : voir la [feuille de route](ROADMAP.md) (58 étapes,
toutes livrées), l'[architecture C4](docs/architecture/README.md), les [26 ADR](docs/adr/README.md) et le
[guide de démonstration](docs/demo.md).

## En bref

- **5 microservices** (Go, Python) : saga de commande sur NATS JetStream avec outbox PostgreSQL, et
  analyse des commandes avec **DuckDB** (projection du stream d'événements).
- **Console web** en React et **TanStack Query** (cache, mutations, invalidation, relecture pendant la
  saga), servie par le Gateway sur la même origine que l'API.
- **Infrastructure as code** : Terraform (VPC, EKS, RDS, Karpenter, Pod Identity, S3, KMS), deux
  environnements (`dev`, `staging`), modules testés (`terraform test`), Checkov, tflint, conftest.
- **GitOps** : Argo CD app-of-apps, add-ons par profil de cluster, services par environnement,
  previews par pull request, promotion dev → staging → prod par PR.
- **Livraison progressive** : canary Argo Rollouts piloté par l'analyse Prometheus des SLO.
- **Observabilité** : OpenTelemetry de bout en bout, Prometheus, Loki, Tempo, Grafana, SLO as code
  (Sloth), alertes multi-fenêtres, runbooks.
- **Sécurité** : images signées (Cosign keyless), SBOM, provenance SLSA 3, Trivy, Kyverno (CEL),
  External Secrets, NetworkPolicies zero trust, Pod Security `restricted`, Falco.
- **Fiabilité** : tests de charge k6 avec seuils SLO, Chaos Mesh, Velero (RPO/RTO), KEDA.
- **Plateforme interne** : catalogue Backstage, TechDocs, golden path testé, bases en libre-service
  (Crossplane), FinOps (OpenCost).
- **CI** : GitHub Actions (actions épinglées par SHA, OIDC, Scorecard) et Jenkins (JCasC, agents
  Kubernetes éphémères, BuildKit rootless), e2e sur kind.

## Architecture cible

```mermaid
flowchart LR
  dev[Développeur] -->|PR| gh[GitHub]
  gh -->|Actions : test, scan, build, sign| ghcr[(GHCR)]
  gh -->|OIDC| tf[Terraform]
  tf --> aws[AWS : VPC, EKS, RDS, Secrets Manager]
  gh -->|manifests| argo[Argo CD]
  argo --> eks

  subgraph eks[Cluster EKS]
    web[web React] -->|/api| gw
    gw[gateway] --> orders
    gw --> catalog
    gw --> analytics[analytics DuckDB]
    orders -->|OrderCreated| nats[(NATS JetStream)]
    nats --> inventory
    nats -->|rejeu| analytics
    orders --> rds[(PostgreSQL)]
    kyv[Kyverno] -.politiques.-> gw
    otel[OTel Collector] --> prom[Prometheus]
    otel --> tempo[Tempo]
    otel --> loki[Loki]
    prom --> graf[Grafana]
  end
```

## Stack

| Domaine | Outils |
| --- | --- |
| Microservices | Go (`gateway`, `catalog`, `orders`), Python FastAPI (`inventory`, `analytics`), PostgreSQL, NATS JetStream, DuckDB |
| Front-end | React 19, TypeScript, TanStack Query, Vite, Vitest, Testing Library, nginx non privilégié |
| Conteneurs | Docker multi-stage, images distroless non-root, buildx multi-arch, GHCR |
| CI/CD | GitHub Actions (workflows réutilisables, matrices dynamiques, OIDC), Jenkins (Jenkinsfile déclaratif, JCasC, multibranche), release-please |
| Infrastructure | Terraform (modules + environnements), AWS VPC/EKS/RDS, Karpenter, tflint, Checkov, Infracost |
| Kubernetes | Helm, kind, Tilt, kubeconform, kube-score |
| GitOps | Argo CD (app-of-apps, ApplicationSets), Argo Rollouts |
| Observabilité | OpenTelemetry, Prometheus, Alertmanager, Grafana, Loki, Tempo, Sloth (SLO) |
| Sécurité | Trivy, Syft, Cosign, SLSA, Kyverno, OPA/conftest, External Secrets, Falco, gitleaks |
| Fiabilité | k6, Chaos Mesh, Velero, KEDA |
| Plateforme | Backstage, Crossplane, OpenCost |

## Organisation du dépôt

```text
.
├── services/        # Code des microservices (un dossier par service)
├── deploy/
│   ├── helm/        # Chart générique et values par service/environnement
│   ├── argocd/      # App-of-apps, projets et ApplicationSets (add-ons, services, previews)
│   ├── platform/    # Add-ons de cluster par profil et valeurs par cluster
│   ├── observability/ # SLO (Sloth), tableaux de bord, tests d'alertes
│   ├── chaos/       # Expériences Chaos Mesh
│   └── previews/    # Socle des environnements de preview
├── ci/jenkins/      # Contrôleur Jenkins as code (image, plugins, JCasC)
├── infra/
│   └── terraform/   # modules/ réutilisables et envs/ (dev, staging)
├── policy/          # Règles conftest (Rego) sur Terraform
├── templates/       # Golden path Backstage (nouveau microservice)
├── tests/load/      # Tests de charge k6
├── docs/
│   ├── architecture/ # Vues C4
│   ├── adr/         # Architecture Decision Records
│   └── runbooks/    # Procédures d'exploitation
└── .github/         # Workflows CI/CD et modèles
```

## Démarrage

Prérequis : `make`, `pre-commit`, Docker. Les outils propres à chaque phase (Go, Terraform, kind, Helm…)
sont listés dans la documentation de la phase concernée.

```bash
make help        # liste les cibles disponibles
make bootstrap   # installe les hooks pre-commit
make lint        # lance toutes les vérifications locales
make up          # démarre gateway, catalog, orders, inventory, analytics, PostgreSQL et NATS
cd services/web && npm ci && npm run dev   # console sur http://localhost:5173
make smoke       # test de bout en bout : commande -> événement -> réservation -> indicateurs
make down
```

## Images publiées

Chaque merge sur `main` publie les images multi-architecture (`linux/amd64`, `linux/arm64`) sur GHCR,
avec SBOM et attestation de provenance BuildKit :
`ghcr.io/meriem52/shopflow-<service>:<sha>` et `:main`. Les tags de release (`orders-v1.2.3`)
produisent aussi `:1.2.3` et `:1.2`.

## Décisions d'architecture

Les choix structurants sont consignés dans [`docs/adr`](docs/adr). Point de départ :
[ADR 0001 — Monorepo et choix de la stack](docs/adr/0001-monorepo-et-stack.md).

## Licence

[MIT](LICENSE)
