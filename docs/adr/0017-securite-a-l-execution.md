# ADR 0017 — Sécurité à l'exécution : secrets, réseau zero trust, Pod Security et détection

- Statut : accepté
- Date : 2026-12-24

## Contexte

Après la chaîne d'approvisionnement ([ADR 0015](0015-chaine-d-approvisionnement.md)) et l'admission
([ADR 0016](0016-politiques-d-admission-kyverno.md)), il reste ce qui se passe une fois les pods lancés :
d'où viennent leurs secrets, quels flux réseau ils peuvent ouvrir, quels privilèges l'API server leur refuse
et comment repérer un comportement anormal. Sur `aws-dev`, `orders` attendait encore un Secret créé à la
main, et le VPC CNI n'appliquait pas les NetworkPolicies.

## Décision

**Secrets : External Secrets Operator** (add-on `external-secrets`, chart 3.0.0).

- Un `ClusterSecretStore` nommé `shopflow` par cluster : AWS Secrets Manager avec l'identité Pod Identity du
  contrôleur sur EKS (module `external_secrets_identity`, lecture des seuls secrets listés), magasin `fake`
  au même format sur kind. Les `ExternalSecret` des services sont identiques partout.
- Le chart des services rend un `ExternalSecret` par entrée `externalSecrets.secrets` (gabarit ESO) ; `orders`
  y construit son `DATABASE_URL` à partir du JSON de connexion.
- **Mot de passe RDS en attribut write-only** : généré par une ressource éphémère `random_password`, transmis
  à RDS (`password_wo`) et à Secrets Manager (`secret_string_wo`) sans jamais être écrit dans l'état ni dans
  le plan Terraform. Rotation : incrémenter `password_version`. Le mot de passe géré par RDS a été abandonné :
  son secret porte un nom aléatoire qu'aucun `ExternalSecret` ne peut référencer sans copie manuelle d'ARN.
- Jenkins : compte admin et jeton GitHub depuis `shopflow-ci/jenkins`, exposés en credentials par le plugin
  *kubernetes-credentials-provider*.

**Réseau zero trust.**

- Une `GeneratingPolicy` Kyverno pose `default-deny-all` (entrée et sortie) dans chaque namespace de
  services, y compris ceux qui existaient avant elle ; chaque service n'ouvre que ses flux (chart).
- Sur EKS, l'agent NetworkPolicy du VPC CNI est activé (`enableNetworkPolicy`) : les politiques, jusque-là
  ignorées, sont appliquées (NATS n'est plus joignable que par `orders` et `inventory`).

**Pod Security Standards `restricted`** posés par l'ApplicationSet sur les namespaces des services
(`enforce`, `warn`, `audit`, version épinglée v1.33) : l'API server refuse tout pod privilégié, même si
Kyverno était indisponible.

**Détection : Falco** (add-on `falco`, sonde eBPF moderne, sans module noyau), règles ShopFlow pour les
conteneurs de services : shell, gestionnaire de paquets, écriture hors de `/tmp`. Événements JSON vers Loki,
compteurs vers Prometheus, alertes avec runbook.

**Jenkins durci** : matrice de droits par groupe (admins, développeurs, lecture seule), secrets par External
Secrets, construction d'images par **BuildKit rootless** dans un pod agent non root et non privilégié, sans
socket Docker. Kaniko, prévu à l'origine, a été archivé par son éditeur en 2025.

## Alternatives écartées

- **Secrets Store CSI Driver** : monte les secrets en fichiers, mais les services lisent des variables
  d'environnement et il faudrait le pilote sur chaque nœud.
- **Sealed Secrets / SOPS** : les secrets chiffrés vivent dans Git et leur rotation passe par un commit.
- **Cilium** à la place du VPC CNI : plus riche (politiques L7, Hubble), mais remplace le CNI managé d'EKS.
- **Tetragon** : détection et blocage en eBPF, plus jeune côté règles ; Falco a un jeu de règles mûr.

## Conséquences

- Un nouveau secret de service se déclare dans Terraform (conteneur et droit de lecture d'ESO) puis dans les
  valeurs du service : aucune valeur ne transite par Git ni par l'état Terraform.
- La rotation du mot de passe RDS implique un redémarrage de `orders` (variable lue au démarrage).
- Sans compte AWS, la lecture réelle dans Secrets Manager, l'agent NetworkPolicy du VPC CNI et Falco sur les
  nœuds EKS n'ont pas été exécutés ; leurs équivalents sont testés sur kind (magasin `fake`, kindnet qui
  applique les NetworkPolicies, Falco en eBPF) et la configuration AWS par `terraform test`.
