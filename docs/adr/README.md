# Architecture Decision Records

Format : un fichier `NNNN-titre-court.md` par décision, avec les sections Contexte, Décision, Conséquences.
Une décision remplacée n'est pas supprimée : son statut passe à « remplacé par ADR NNNN ».

| N° | Titre | Statut |
| --- | --- | --- |
| [0001](0001-monorepo-et-stack.md) | Monorepo et choix de la stack | accepté |
| [0002](0002-versionnage-et-releases.md) | Conventional Commits et releases automatisées | accepté |
| [0003](0003-messagerie-nats-jetstream.md) | Messagerie asynchrone avec NATS JetStream | accepté |
| [0004](0004-jenkins-en-complement-de-github-actions.md) | Jenkins en complément de GitHub Actions | accepté |
| [0005](0005-bibliotheque-partagee-jenkins.md) | Bibliothèque partagée Jenkins et promotion déclenchée par tag | accepté |
| [0006](0006-add-ons-plateforme-en-gitops.md) | Add-ons plateforme gérés en GitOps | accepté |
| [0007](0007-gateway-api-avec-envoy-gateway.md) | Point d'entrée Gateway API avec Envoy Gateway | accepté |
| [0008](0008-dns-et-certificats-sur-aws.md) | DNS public et certificats sur AWS : Route53, Pod Identity et Let's Encrypt DNS-01 | accepté |
| [0009](0009-exposition-https-sur-eks.md) | Exposition HTTPS sur EKS : AWS Load Balancer Controller, NLB en cibles IP et TLS dans Envoy | accepté |
| [0010](0010-clusters-eks-dans-argocd.md) | Clusters EKS dans Argo CD : rôle IAM, Access Entry et découverte par labels | accepté |
| [0011](0011-noeuds-applicatifs-avec-karpenter.md) | Nœuds applicatifs sur EKS : Karpenter géré par Argo CD | accepté |
| [0012](0012-nats-jetstream-sur-eks.md) | NATS JetStream sur EKS : trois serveurs, volumes EBS et stream répliqué | accepté |
| [0013](0013-opentelemetry.md) | OpenTelemetry comme seul standard de télémétrie applicative | accepté |
| [0014](0014-pipeline-observabilite.md) | Pipeline d'observabilité : collectors OpenTelemetry, Prometheus, Loki, Tempo et SLO as code | accepté |
| [0015](0015-chaine-d-approvisionnement.md) | Chaîne d'approvisionnement logicielle : scans, SBOM, signatures et provenance | accepté |
| [0016](0016-politiques-d-admission-kyverno.md) | Politiques d'admission avec Kyverno (CEL) et règles conftest sur Terraform | accepté |
| [0017](0017-securite-a-l-execution.md) | Sécurité à l'exécution : secrets, réseau zero trust, Pod Security et détection | accepté |
| [0018](0018-livraison-progressive-argo-rollouts.md) | Livraison progressive : canary Argo Rollouts piloté par Prometheus | accepté |
| [0019](0019-autoscaling-evenementiel-keda.md) | Autoscaling sur événements (KEDA) et consolidation Karpenter | accepté |
| [0020](0020-chaos-engineering.md) | Chaos engineering avec Chaos Mesh | accepté |
| [0021](0021-sauvegarde-et-reprise-velero.md) | Sauvegarde et reprise avec Velero (RPO et RTO) | accepté |
| [0022](0022-environnements-de-preview.md) | Environnements de preview par pull request | accepté |
| [0023](0023-multi-cluster-et-promotion.md) | Multi-cluster : staging sur son propre cluster et promotion dev → staging → prod | accepté |
| [0024](0024-finops-opencost.md) | FinOps : OpenCost, labels de coûts et tableau de bord par équipe | accepté |
| [0025](0025-bases-en-libre-service-crossplane.md) | Bases PostgreSQL en libre-service avec Crossplane | accepté |
| [0026](0026-portail-developpeur-backstage.md) | Portail développeur : catalogue Backstage, TechDocs et golden path | accepté |
| [0027](0027-analyse-des-commandes-duckdb.md) | Analyse des commandes : projection du stream ORDERS dans DuckDB | accepté |
| [0028](0028-console-web-tanstack-query.md) | Console web : React et TanStack Query, servie sur la même origine que l'API | accepté |
