# Infrastructure AWS (Terraform)

```text
infra/terraform/
├── bootstrap/        # backend d'état : S3 chiffré KMS, versionné, accès TLS uniquement (appliqué une fois)
├── modules/
│   └── network/      # VPC multi-AZ, sous-réseaux public / privé / données, NAT, VPC endpoints, flow logs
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
