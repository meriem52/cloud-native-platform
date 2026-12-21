# ADR 0010 — Clusters EKS dans Argo CD : rôle IAM, Access Entry et découverte par labels

- Statut : accepté
- Date : 2026-12-21

## Contexte

Le profil `aws` des add-ons (ADR 0008 et 0009) était décrit et validé par rendu, mais aucun cluster EKS
n'était enregistré dans Argo CD. L'enregistrement prévu (`argocd cluster add`) crée un ServiceAccount
administrateur et stocke son token de longue durée dans Argo CD. Il fallait aussi écrire l'endpoint de
l'API, connu seulement après `terraform apply`, dans l'ApplicationSet. Enfin, les services n'étaient
déployés que sur le cluster d'Argo CD, avec des routes en HTTP.

## Décision

- **Un Argo CD central** déploie sur les clusters distants. Il s'authentifie par IAM : le Secret de cluster
  porte un `awsAuthConfig` (nom du cluster, rôle à assumer) et aucun identifiant.
- **Module Terraform `argocd-access`** : un rôle `<cluster>-argocd-deployer` sans permission AWS,
  assumable par des rôles IAM précis (ni compte entier, ni utilisateur), et une **Access Entry** EKS.
  La politique est `AmazonEKSClusterAdminPolicy`, car les add-ons créent des CRD, des webhooks et des
  ClusterRoles.
- **Découverte par labels** : le générateur `clusters` des ApplicationSets lit les Secrets labellisés
  `shopflow.io/profile` (add-ons) et `shopflow.io/env` (services). Les labels sont versionnés dans
  `deploy/argocd/clusters/<cluster>.yaml` ; l'endpoint, l'AC et le rôle viennent de Terraform. Le
  script `argocd-cluster-add.sh` assemble les deux. Le cluster d'Argo CD reste déclaré en dur : une
  erreur sur un Secret ne peut pas supprimer ses Applications.
- **HTTPS imposé** : sur le profil `aws`, le listener `http` n'accepte que la route de redirection 301 du
  namespace du `Gateway`. Le nom public d'un service sur un cluster est une valeur
  `values-<cluster>.yaml` du chart, appliquée après celles de l'environnement.

## Alternatives écartées

| Option | Raison |
| --- | --- |
| `argocd cluster add` | Token administrateur de longue durée à stocker et à renouveler |
| Endpoint et AC écrits dans Git | Changent à chaque recréation du cluster, erreurs de recopie |
| Un Argo CD par cluster | Autant d'installations à maintenir, promotion entre environnements moins lisible |
| Redirection portée par chaque service | Oubli possible ; le chart devrait connaître les listeners du cluster |

## Conséquences

- Qui contrôle l'identité IAM d'Argo CD administre les clusters enregistrés. Le périmètre des Applications
  est borné par les AppProjects : `shopflow` n'accepte que les namespaces `shopflow-*` du cluster local et
  des endpoints `*.eks.amazonaws.com`.
- L'API EKS reste privée par défaut. Un Argo CD hors du VPC demande d'ouvrir l'endpoint public à ses seules
  adresses (`api_public_access_cidrs`, `0.0.0.0/0` refusé).
- Le Secret est à régénérer si le cluster est recréé (nouvel endpoint, nouvelle AC).
- Le nom de la gateway évite l'apex de la zone : le TXT de propriété d'external-dns, préfixé, sortirait de
  la zone.
- La CI valide tout sauf l'appel à AWS, faute de compte : le Secret, les Applications générées sur kind et
  la redirection HTTP.
- `aws-dev` n'est pas encore utilisable de bout en bout : il manque les nœuds de Karpenter (J30f), NATS
  (J30g) et le Secret de base de données (J43).
