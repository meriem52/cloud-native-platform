# ADR 0011 — Nœuds applicatifs sur EKS : Karpenter géré par Argo CD

- Statut : accepté
- Date : 2026-12-22

## Contexte

Les nœuds système d'EKS (managed node group) sont réservés par le taint `CriticalAddonsOnly`. Les
applications et la plupart des add-ons n'avaient donc aucun nœud sur `aws-dev`. Terraform créait déjà le
rôle des nœuds Karpenter, la file SQS et les règles EventBridge d'interruption, mais pas le contrôleur.

Deux défauts du module `eks` auraient de plus empêché tout nœud de devenir `Ready` : aucun rôle ne portait
les droits ENI du VPC CNI, et le CNI n'était installé qu'après le node group, dont la création attend des
nœuds `Ready`.

## Décision

- **Contrôleur en add-on GitOps** du profil `aws` (chart OCI `public.ecr.aws/karpenter/karpenter`), dans
  `kube-system`, deux réplicas sur les nœuds système. Karpenter ne tourne jamais sur un nœud qu'il gère.
- **Identité par Pod Identity** (module Terraform `karpenter`) : les politiques IAM publiées par le projet
  amont pour la version déployée, recopiées sans modification, comme pour l'AWS Load Balancer Controller
  (ADR 0009). Elles limitent les écritures aux ressources taguées pour le cluster et `iam:PassRole` au
  seul rôle des nœuds.
- **`NodePool` par profil, `EC2NodeClass` par cluster**. Le premier décrit une politique (architectures,
  Spot, limites, consolidation) sans rien de propre à un cluster. Le second contient le nom du rôle et
  les tags de découverte. Un add-on peut donc déclarer `clusterManifests: true` : Argo CD ajoute la source
  `clusters/<cluster>/manifests/<add-on>/`.
- **Noms prévisibles** : le rôle des nœuds s'appelle `<cluster>-karpenter-node`, sans suffixe aléatoire, et
  le groupe de sécurité du cluster porte le tag `karpenter.sh/discovery`. La CI vérifie que Git et
  Terraform concordent.
- **Un seul `NodePool`** : Spot et à la demande, arm64 et amd64, familles `c`, `m` et `r` récentes de 2 à
  8 vCPU, plafond de 32 vCPU et 128 Gio, un nœud perturbé à la fois.
- **AMI épinglée** (`al2023@vAAAAMMJJ`) : une mise à jour est une PR, puis un remplacement progressif.
- **VPC CNI** : droits ENI par Pod Identity sur `kube-system/aws-node`, add-ons réseau installés avant les
  nœuds.

## Alternatives écartées

| Option | Raison |
| --- | --- |
| Cluster Autoscaler | Un node group par type d'instance, montée en charge plus lente, pas de consolidation |
| EKS Auto Mode | Surcoût par instance, moins de contrôle sur l'AMI et les add-ons déjà en place |
| Contrôleur installé par Terraform (`helm_release`) | Terraform devrait joindre l'API privée ; deux outils pour les add-ons |
| `EC2NodeClass` dans les manifestes du profil | Un sélecteur générique prendrait les sous-réseaux d'un autre cluster du compte |
| AMI `@latest` | Remplacement des nœuds à chaque publication, sans relecture |

## Conséquences

- Monter Karpenter de version demande trois changements dans la même PR : le chart, les politiques IAM et
  `controller_version`. La CI vérifie que la version Terraform suit l'image rendue.
- L'AMI épinglée est à renouveler régulièrement : elle porte les correctifs de sécurité des nœuds.
- Une interruption Spot est annoncée deux minutes avant : les services doivent garder plusieurs réplicas et
  un PDB.
- Les instances Karpenter ne sont pas dans l'état Terraform : supprimer le `NodePool` avant un
  `terraform destroy`.
- La CI valide les manifestes contre les CRD sur kind, sans lancer de nœud, faute de compte AWS.
