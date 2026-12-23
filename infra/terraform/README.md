# Infrastructure AWS (Terraform)

```text
infra/terraform/
├── bootstrap/        # backend d'état : S3 chiffré KMS, versionné, accès TLS uniquement (appliqué une fois)
├── modules/
│   ├── network/      # VPC multi-AZ, sous-réseaux public / privé / données, NAT, VPC endpoints, flow logs
│   ├── eks/          # EKS : API privée, Secrets chiffrés KMS, Access Entries, nœuds système Graviton, add-ons, Karpenter
│   ├── data/         # RDS PostgreSQL 17 : chiffré, Multi-AZ, TLS forcé, mot de passe géré dans Secrets Manager
│   ├── workload-identity/  # EKS Pod Identity : un rôle IAM au moindre privilège par ServiceAccount
│   ├── platform-dns/ # zone Route53 du cluster + rôles Pod Identity d'external-dns et de cert-manager (DNS-01)
│   ├── argocd-access/ # rôle assumé par l'Argo CD central + Access Entry EKS
│   ├── karpenter/    # rôle Pod Identity du contrôleur Karpenter (politiques amont)
│   └── load-balancer-controller/  # rôle Pod Identity de l'AWS Load Balancer Controller (politique amont)
└── envs/
    └── dev/          # composition des modules pour l'environnement dev
```

## Principes

- **Modules réutilisables, environnements minces** : `envs/<env>` ne fait que composer des modules avec
  des valeurs. Les différences dev / prod sont des variables (ex. `single_nat_gateway`).
- **État distant sécurisé** : S3 chiffré par KMS, versionné, bloc d'accès public, TLS obligatoire et
  **verrouillage natif S3** (`use_lockfile = true`), sans table DynamoDB.
- **Réseau** : 3 tiers par zone. Privé en /19 pour laisser de la place aux IP de pods (VPC CNI). Données
  sans route Internet. Tags de découverte EKS (`kubernetes.io/role/*-elb`) et Karpenter.
  Endpoints S3 (gateway) et ECR / STS / Logs / Secrets Manager (interface) pour éviter la NAT.
  Groupe de sécurité par défaut vidé, flow logs vers CloudWatch.

- **EKS** : authentification par **Access Entries** (plus de ConfigMap `aws-auth`), sans admin
  implicite du créateur ; API privée par défaut ; tous les logs du plan de contrôle ; Secrets chiffrés
  par KMS ; nœuds système Graviton AL2023 avec taint `CriticalAddonsOnly` ; les applications tournent sur
  des nœuds **Karpenter** (rôle de nœud, file SQS et règles EventBridge d'interruption Spot fournis).
  Le VPC CNI reçoit ses droits ENI par Pod Identity et s'installe avant les nœuds, qui sans lui
  resteraient `NotReady` ; les rôles des nœuds n'ont pas ces droits. Le driver **EBS CSI** (volumes des
  StatefulSets, ex. NATS) a lui aussi son rôle Pod Identity et tourne sur les nœuds système.
- **RDS** : mot de passe administrateur généré par RDS dans Secrets Manager (jamais dans l'état),
  `rds.force_ssl`, authentification IAM, Performance Insights, Enhanced Monitoring, stockage gp3
  auto-extensible, sauvegardes 7 jours minimum (validé par le module).
- **Pod Identity** : le module refuse les actions `*` / `service:*` et les ressources `*`, sauf pour les
  actions de liste Route53 qu'AWS ne permet pas de restreindre (`ListHostedZones`, `ListHostedZonesByName`),
  seules dans leur statement. Conditions IAM optionnelles par statement. Le rôle n'est assumable que
  depuis le cluster déclaré (`aws:RequestTag/eks-cluster-name`). Seule exception : `managed_policy_arns`,
  réservé aux politiques de référence maintenues par l'éditeur d'un add-on.
- **DNS des add-ons** (`platform-dns`, [ADR 0008](../../docs/adr/0008-dns-et-certificats-sur-aws.md)) :
  zone publique dédiée au cluster ; external-dns n'écrit que dans cette zone, cert-manager n'y crée que
  des `TXT` `_acme-challenge.*`. Après le premier `apply`, déléguer le sous-domaine depuis la zone
  parente avec l'output `dns_name_servers`.
- **AWS Load Balancer Controller** (`load-balancer-controller`,
  [ADR 0009](../../docs/adr/0009-exposition-https-sur-eks.md)) : la politique IAM est celle publiée
  par le projet amont pour la version déployée (`iam-policy.json`, recopiée sans modification et
  adaptée à la partition), attachée par `workload-identity` via `managed_policy_arns`. Un test vérifie
  que les créations et suppressions d'ELB et de groupes de sécurité restent conditionnées aux tags du
  contrôleur.
- **Karpenter** (`karpenter`, [ADR 0011](../../docs/adr/0011-noeuds-applicatifs-avec-karpenter.md)) :
  politiques IAM amont de la version déployée (`policies/`), variables CloudFormation remplacées par
  Terraform. Les tests vérifient qu'aucune variable ne reste, que `iam:PassRole` vise le seul rôle des
  nœuds et que seules les instances taguées pour le cluster peuvent être supprimées. Le contrôleur et ses
  `NodePool` sont déployés par Argo CD ([`deploy/platform`](../../deploy/platform/README.md)).
- **Accès d'Argo CD** (`argocd-access`, [ADR 0010](../../docs/adr/0010-clusters-eks-dans-argocd.md)) :
  rôle sans permission AWS, assumable par les seuls rôles listés dans `argocd_hub_principal_arns`, lié au
  cluster par une Access Entry. L'output `argocd_cluster` alimente `scripts/argocd-cluster-add.sh`.

## Utilisation

```bash
# 1. Une fois par compte
terraform -chdir=bootstrap init && terraform -chdir=bootstrap apply
# 2. Environnement
cp envs/dev/backend.hcl.example envs/dev/backend.hcl   # renseigner le bucket et la clé KMS
terraform -chdir=envs/dev init -backend-config=backend.hcl
terraform -chdir=envs/dev plan
```

## Qualité et tests (workflow `Terraform`)

| Outil | Rôle |
| --- | --- |
| `terraform fmt` / `validate` | Format et cohérence de chaque racine et module |
| `terraform test` | Tests de modules avec **provider simulé** (`mock_provider`) : exécutés sans compte AWS |
| `tflint` + ruleset AWS | Erreurs et mauvaises pratiques spécifiques aux ressources AWS |
| Checkov | Policy-as-code sécurité ; chaque exception est justifiée par un `#checkov:skip` commenté |
| `plan` sur PR | `envs/dev` planifié avec le rôle **lecture seule** assumé via OIDC, plan publié en commentaire de PR |
| Infracost | Différentiel de coût mensuel commenté sur la PR (actif si le secret `INFRACOST_API_KEY` existe) |

## CI sans clés : OIDC GitHub → AWS

Le module `modules/github-oidc`, appliqué par `bootstrap`, crée :

- le fournisseur OIDC `token.actions.githubusercontent.com` ;
- `github-terraform-plan` : `ReadOnlyAccess` + accès à l'état, assumable seulement par ce dépôt
  (`pull_request` et `main`) ;
- `github-terraform-apply` : assumable seulement depuis l'environnement GitHub protégé `aws-dev`
  (revue obligatoire).

Après `bootstrap`, renseigner les variables GitHub `AWS_PLAN_ROLE_ARN`, `TF_STATE_BUCKET` et `AWS_REGION`.
Tant qu'elles sont absentes, le job `plan` est ignoré : le dépôt reste vert sans compte AWS.
