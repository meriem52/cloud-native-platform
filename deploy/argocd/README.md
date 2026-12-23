# GitOps avec Argo CD

```text
deploy/argocd/
├── install/values.yaml     # valeurs du chart argo-cd (OCI ghcr.io/argoproj/argo-helm)
├── root.yaml               # Application racine (app-of-apps)
├── clusters/<cluster>.yaml # clusters distants : nom, labels (profil, environnement), racine Terraform
└── apps/
    ├── 00-project.yaml     # AppProject shopflow : dépôt, namespaces et ressources autorisés
    ├── 05-platform.yaml    # AppProject + ApplicationSet des add-ons plateforme (voir deploy/platform)
    └── 10-services.yaml    # ApplicationSet : une Application par environnement × service, et par cluster distant × service
```

## Démarrage

```bash
make kind-up                  # cluster local avec Envoy Gateway (Gateway « shopflow »)
./scripts/argocd-up.sh        # Argo CD + Application racine
```

## Principes

- **App-of-apps** : seule `root.yaml` est appliquée à la main ; tout le reste vient de Git.
- **ApplicationSet matrix** : environnements (`dev`, `prod`) ou clusters distants × dossiers `deploy/helm/values/*`.
  Ajouter un service = ajouter son dossier de valeurs.
- **Politique par environnement** : `dev` en synchro automatique (prune, self-heal) ; `prod` en
  synchro manuelle, bloquée le week-end par une *sync window*.
- **Clusters distants** : tout Secret de cluster labellisé reçoit ses add-ons (`shopflow.io/profile`) et
  ses services (`shopflow.io/env`), nommés `<nom>-<cluster>`. Voir [Clusters distants](#clusters-distants-eks).
- **Sync waves** : AppProject (-10), services métier (0), `orders` (1), `gateway` (2). La santé
  des Applications enfant est déclarée dans `argocd-cm` pour que les vagues s'attendent.
- **Add-ons plateforme** : cert-manager, external-dns, metrics-server, envoy-gateway (et, sur EKS,
  aws-load-balancer-controller, karpenter et nats) sont déployés par l'ApplicationSet `platform-addons` (vague -5) dans
  le projet `platform`, avant les services.
  Détails dans [`deploy/platform`](../platform/README.md).
- **Hook PostSync** : en `dev`, un Job de smoke test interroge la sonde de readiness du service ;
  une synchro n'est réussie que si le service répond. Le pod du hook a sa propre NetworkPolicy.

## Clusters distants (EKS)

L'Argo CD central déploie sur un cluster EKS en assumant un rôle IAM : ni kubeconfig, ni token
([ADR 0010](../../docs/adr/0010-clusters-eks-dans-argocd.md)).

```text
Argo CD (rôle IAM du hub) ──AssumeRole──▶ <cluster>-argocd-deployer ──Access Entry──▶ API EKS
```

Prérequis : les ServiceAccounts `argocd-application-controller`, `argocd-applicationset-controller` et
`argocd-server` ont une identité IAM (EKS Pod Identity ou IRSA) autorisée à faire `sts:AssumeRole` et
`sts:TagSession` sur `<cluster>-argocd-deployer`, et Argo CD joint l'API du cluster.

```bash
# 1. Terraform (infra/terraform/envs/dev) : rôle, Access Entry et, si besoin, accès réseau à l'API
#      argocd_hub_principal_arns = ["arn:aws:iam::<compte>:role/<rôle du hub>"]
#      api_public_access_cidrs   = ["<IP de sortie du hub>/32"]   # inutile si le hub est dans le VPC
terraform -chdir=infra/terraform/envs/dev apply
# 2. Relire puis appliquer le Secret (contexte kubectl = cluster d'Argo CD)
DRY_RUN=true ./scripts/argocd-cluster-add.sh aws-dev
./scripts/argocd-cluster-add.sh aws-dev
# 3. Suivre les Applications générées
kubectl -n argocd get applications -l shopflow.io/cluster=aws-dev
```

- **Ajouter un cluster** : créer `clusters/<cluster>.yaml`, ses valeurs d'add-ons dans
  `deploy/platform/clusters/<cluster>/`, au besoin `deploy/helm/values/<service>/values-<cluster>.yaml`,
  puis lancer le script. Aucun ApplicationSet n'est à modifier.
- **Retirer un cluster** : `kubectl -n argocd delete secret cluster-<cluster>`. Ses Applications
  disparaissent, celles des autres clusters ne bougent pas. Ne pas compter dessus pour nettoyer le
  cluster : une fois le Secret supprimé, Argo CD n'y a plus accès.

## Vérification en CI (`.github/workflows/argocd.yml`)

kubeconform avec les schémas des CRD Argo CD, puis installation réelle sur kind : l'Application
racine doit être `Synced`/`Healthy` et l'ApplicationSet doit générer le bon nombre d'Applications
avec les politiques attendues (auto-sync, waves, namespace, hook). Un second job installe les
add-ons plateforme sur un autre cluster kind, à la révision de la PR, et teste leur fonctionnement. Il
enregistre aussi un cluster EKS fictif avec `argocd-cluster-add.sh`, vérifie les Applications générées et
leur acceptation par les AppProjects, puis le retire. L'authentification IAM réelle n'est pas testée en CI
(aucun compte AWS).
