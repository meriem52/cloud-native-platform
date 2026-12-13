# ShopFlow — Cloud-Native Platform

[![Repo hygiene](https://github.com/meriem52/cloud-native-platform/actions/workflows/repo-hygiene.yml/badge.svg)](https://github.com/meriem52/cloud-native-platform/actions/workflows/repo-hygiene.yml)
![License](https://img.shields.io/badge/license-MIT-blue)

Plateforme cloud-native de bout en bout, construite comme on le ferait en production : des microservices
d'exemple (une plateforme de commandes, « ShopFlow ») déployés sur Kubernetes (AWS EKS), une infrastructure
entièrement décrite en Terraform, une livraison GitOps avec Argo CD, une observabilité unifiée
OpenTelemetry, et une chaîne d'approvisionnement logicielle sécurisée (SBOM, signature, policy-as-code).

Le projet avance par incréments quotidiens : voir la [feuille de route](ROADMAP.md).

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
    gw[gateway] --> orders
    gw --> catalog
    orders -->|OrderCreated| nats[(NATS JetStream)]
    nats --> inventory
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
| Microservices | Go (`gateway`, `catalog`, `orders`), Python FastAPI (`inventory`), PostgreSQL, NATS JetStream |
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
│   └── gitops/      # Applications Argo CD (app-of-apps, ApplicationSets)
├── ci/jenkins/      # Contrôleur Jenkins as code (image, plugins, JCasC)
├── infra/
│   └── terraform/   # modules/ réutilisables et envs/ (dev, staging, prod)
├── platform/        # Add-ons du cluster : observabilité, sécurité, policies
├── docs/
│   ├── adr/         # Architecture Decision Records
│   └── runbooks/    # Procédures d'exploitation
└── .github/         # Workflows CI/CD et modèles
```

Les dossiers apparaissent au fil des incréments de la feuille de route.

## Démarrage

Prérequis : `make`, `pre-commit`, Docker. Les outils propres à chaque phase (Go, Terraform, kind, Helm…)
sont listés dans la documentation de la phase concernée.

```bash
make help        # liste les cibles disponibles
make bootstrap   # installe les hooks pre-commit
make lint        # lance toutes les vérifications locales
make up          # démarre gateway, catalog, orders, inventory, PostgreSQL et NATS
make smoke       # test de bout en bout : commande -> événement -> réservation de stock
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
