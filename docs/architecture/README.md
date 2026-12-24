# Architecture de ShopFlow (C4)

Vue d'ensemble consolidée de la plateforme (J58). Les diagrammes suivent le modèle C4 : contexte,
conteneurs, déploiement, puis les flux de livraison. Chaque choix renvoie à son ADR
([index](../adr/README.md)).

## Niveau 1 — Contexte

```mermaid
C4Context
  title ShopFlow — contexte
  Person(customer, "Client", "Consulte le catalogue et passe commande")
  Person(dev, "Développeur", "Livre par pull request")
  Person(sre, "Équipe plateforme", "Exploite les clusters, la CI et l'observabilité")
  System(shopflow, "ShopFlow", "Plateforme de commandes cloud-native sur Kubernetes")
  System_Ext(github, "GitHub", "Code, Actions, GHCR, pull requests")
  System_Ext(aws, "AWS", "VPC, EKS, RDS, S3, Secrets Manager, Route53")
  System_Ext(le, "Let's Encrypt", "Certificats TLS (DNS-01)")
  Rel(customer, shopflow, "HTTPS")
  Rel(dev, github, "PR, revue")
  Rel(github, shopflow, "Images signées, manifestes (GitOps)")
  Rel(shopflow, aws, "Infrastructure gérée (Terraform, Crossplane)")
  Rel(shopflow, le, "ACME")
  Rel(sre, shopflow, "Grafana, Argo CD, runbooks")
```

## Niveau 2 — Conteneurs

```mermaid
C4Container
  title ShopFlow — conteneurs applicatifs
  Person(customer, "Client")
  System_Boundary(sf, "ShopFlow") {
    Container(web, "web", "React, TanStack Query", "Console : catalogue, commande, ventes")
    Container(gw, "gateway", "Go", "Routage, limite de débit, X-Request-ID")
    Container(catalog, "catalog", "Go", "Catalogue produits")
    Container(orders, "orders", "Go", "Commandes, outbox, saga")
    Container(inventory, "inventory", "Python FastAPI", "Stock, réservations")
    Container(analytics, "analytics", "Python FastAPI, DuckDB", "Indicateurs des commandes")
    ContainerDb(pg, "PostgreSQL 17", "RDS", "Commandes et outbox")
    ContainerQueue(nats, "NATS JetStream", "3 serveurs", "Stream ORDERS")
  }
  Rel(customer, web, "HTTPS /", "Envoy Gateway")
  Rel(web, gw, "HTTPS /api", "même origine")
  Rel(gw, catalog, "HTTP")
  Rel(gw, orders, "HTTP")
  Rel(gw, inventory, "HTTP")
  Rel(gw, analytics, "HTTP")
  Rel(orders, pg, "SQL")
  Rel(orders, nats, "OrderCreated")
  Rel(nats, inventory, "OrderCreated")
  Rel(inventory, nats, "InventoryReserved / Rejected")
  Rel(nats, orders, "Résultat de réservation")
  Rel(nats, analytics, "Rejeu et suivi du stream ORDERS")
```

La saga de commande et le format des événements : [docs/events](../events/README.md),
[ADR 0003](../adr/0003-messagerie-nats-jetstream.md).

## Niveau 2 bis — Plateforme

| Préoccupation | Composants | ADR |
| --- | --- | --- |
| Entrée | Envoy Gateway (Gateway API), NLB, cert-manager, external-dns | [0007](../adr/0007-gateway-api-avec-envoy-gateway.md), [0008](../adr/0008-dns-et-certificats-sur-aws.md), [0009](../adr/0009-exposition-https-sur-eks.md) |
| GitOps | Argo CD (app-of-apps, ApplicationSets add-ons, services, previews) | [0006](../adr/0006-add-ons-plateforme-en-gitops.md), [0010](../adr/0010-clusters-eks-dans-argocd.md), [0022](../adr/0022-environnements-de-preview.md) |
| Calcul | EKS, Karpenter, KEDA | [0011](../adr/0011-noeuds-applicatifs-avec-karpenter.md), [0019](../adr/0019-autoscaling-evenementiel-keda.md) |
| Observabilité | OpenTelemetry, Prometheus, Loki, Tempo, Grafana, Sloth | [0013](../adr/0013-opentelemetry.md), [0014](../adr/0014-pipeline-observabilite.md) |
| Sécurité | Trivy, Cosign, SLSA, Kyverno, External Secrets, Falco, NetworkPolicies, PSS | [0015](../adr/0015-chaine-d-approvisionnement.md), [0016](../adr/0016-politiques-d-admission-kyverno.md), [0017](../adr/0017-securite-a-l-execution.md) |
| Livraison | Argo Rollouts (canary analysé), promotion dev → staging → prod | [0018](../adr/0018-livraison-progressive-argo-rollouts.md), [0023](../adr/0023-multi-cluster-et-promotion.md) |
| Fiabilité | k6, Chaos Mesh, Velero | [0020](../adr/0020-chaos-engineering.md), [0021](../adr/0021-sauvegarde-et-reprise-velero.md) |
| Données et interface | analytics (DuckDB, projection du stream), console web (React, TanStack Query) | [0027](../adr/0027-analyse-des-commandes-duckdb.md), [0028](../adr/0028-console-web-tanstack-query.md) |
| Plateforme interne | Backstage (catalogue, TechDocs, golden path), Crossplane, OpenCost | [0024](../adr/0024-finops-opencost.md), [0025](../adr/0025-bases-en-libre-service-crossplane.md), [0026](../adr/0026-portail-developpeur-backstage.md) |

## Niveau 3 — Déploiement

```mermaid
flowchart TB
  subgraph hub["Cluster d'Argo CD (local : kind)"]
    argocd[Argo CD]
    previews[shopflow-pr-n : previews]
  end
  subgraph dev["aws-dev (EKS, eu-west-3)"]
    devsvc[shopflow-dev : 4 services]
    devdata[(RDS, NATS x3)]
    jenkins[Jenkins]
  end
  subgraph staging["aws-staging (EKS)"]
    stgsvc[shopflow-staging : canary]
    stgdata[(RDS Multi-AZ, NATS x3)]
  end
  subgraph prod["prod (namespace shopflow-prod)"]
    prodsvc[canary + analyse, synchro manuelle]
  end
  argocd -->|auto| devsvc
  argocd -->|auto| stgsvc
  argocd -->|manuel| prodsvc
  argocd --> previews
```

Chaque cluster EKS est décrit par sa racine Terraform (`infra/terraform/envs/<env>`), enregistré dans
Argo CD par `scripts/argocd-cluster-add.sh` et reçoit les add-ons de son profil (`aws`) et ses valeurs
propres (`deploy/platform/clusters/<cluster>`).

## Flux de livraison

```mermaid
sequenceDiagram
  participant Dev as Développeur
  participant GH as GitHub Actions
  participant Reg as GHCR
  participant Git as main (GitOps)
  participant Argo as Argo CD
  participant Roll as Argo Rollouts
  Dev->>GH: PR (tests, lint, Trivy, kind e2e, k6, politiques)
  GH->>Reg: merge : image signée, SBOM, provenance SLSA
  GH->>Git: PR de promotion vers dev (sha-<commit>)
  Git->>Argo: dev synchronisé, smoke test PostSync
  Dev->>GH: promotion manuelle dev → staging, puis staging → prod
  Argo->>Roll: nouvelle révision en staging puis en prod
  Roll->>Roll: canary 20/50/80 %, analyse Prometheus (succès, p95)
  Roll-->>Argo: promu, ou annulé et retour à la version stable
```
