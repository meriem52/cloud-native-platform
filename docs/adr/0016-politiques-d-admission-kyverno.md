# ADR 0016 — Politiques d'admission avec Kyverno (CEL) et règles conftest sur Terraform

- Statut : accepté
- Date : 2026-12-24

## Contexte

Les images sont désormais signées et accompagnées d'un SBOM attesté ([ADR 0015](0015-chaine-d-approvisionnement.md)),
mais rien n'empêche encore un `kubectl apply` d'une image quelconque, root et sans limites, dans un namespace de
services. Côté Terraform, Checkov et Trivy appliquent des règles génériques ; il manque les règles propres à la
plateforme, testées comme du code.

## Décision

- **Kyverno** (add-on `kyverno`, chart 3.9.2, Kyverno 1.19) en contrôleur d'admission, trois réplicas sur EKS.
- Politiques écrites avec les types **CEL** `ValidatingPolicy` et `ImageValidatingPolicy`
  (`policies.kyverno.io/v1`), le format qui remplace `ClusterPolicy` et suit les `ValidatingAdmissionPolicy`
  de Kubernetes :
  - `shopflow-pod-security` : `runAsNonRoot`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]` ;
  - `shopflow-require-resources` : requêtes CPU et mémoire, limite mémoire ;
  - `shopflow-restrict-images` : images `ghcr.io/meriem52/shopflow-*` (et l'image curl du smoke test),
    étiquette fixe ou digest, jamais `latest` ;
  - `shopflow-verify-images` : signature Cosign keyless du workflow *Container images* **et** SBOM CycloneDX attesté ;
    `Deny` et épinglage par digest sur EKS, `Audit` sur kind où les images sont construites localement.
- **Portée** : les namespaces portant `shopflow.io/workloads: "true"`, label posé par l'ApplicationSet des
  services (`managedNamespaceMetadata`). Les namespaces de la plateforme et du système ne sont pas concernés.
- Les politiques sont générées aussi pour les contrôleurs (`autogen`) : un Deployment non conforme est refusé dès
  la synchronisation Argo CD, avec un message clair, au lieu de pods qui n'apparaissent jamais.
- **Tests** (`scripts/policy-check.sh`, workflow *Policies*) : `kyverno test` sur des pods et un Deployment
  conformes ou non, puis `kyverno apply` sur les manifestes réels des quatre services en dev et en prod (smoke
  test compris) : un changement de chart qui violerait une politique échoue en PR, pas en production.
  Sur kind, la CI vérifie que l'admission refuse une image étrangère, l'étiquette `latest` et un pod root.
- **conftest** sur Terraform (`policy/terraform`, Rego v1, tests `conftest verify`) : RDS chiffrée et privée avec
  sauvegardes, rotation des clés KMS, secrets EKS chiffrés et journal d'audit, API EKS jamais ouverte à
  `0.0.0.0/0`, seul le port 443 exposé à Internet, buckets S3 privés et chiffrés, files SQS chiffrées, rétention des
  journaux, pas de politique IAM `*:*`, `default_tags` sur chaque provider.

## Alternatives écartées

- **OPA Gatekeeper** : Rego partout, mais pas de vérification de signatures intégrée ; Kyverno couvre l'admission
  et la vérification d'images avec un seul composant.
- **`ValidatingAdmissionPolicy` natives seules** : pas de vérification de signature ni de rapports de conformité.
- **`ClusterPolicy`** (ancien format Kyverno) : dépréciée à partir de Kyverno 1.19.

## Conséquences

- Un service ajouté par le golden path hérite des politiques sans configuration.
- Kyverno devient un composant critique du chemin d'admission : `failurePolicy: Fail` pour les images, trois
  réplicas et un PDB sur EKS ; les namespaces `kube-system`, `kyverno` et `argocd` sont exclus du webhook.
- La vérification des signatures sur EKS n'a pas été exécutée faute de compte AWS : elle est testée en mode `Audit`
  sur kind et par les commandes `cosign verify` du workflow de publication.
