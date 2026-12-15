# ADR 0006 — Add-ons plateforme gérés en GitOps

- Statut : accepté
- Date : 2026-12-15

## Contexte

Les services s'appuient sur des briques de cluster : l'API `metrics.k8s.io` pour les HPA du chart
`microservice`, des certificats TLS, des enregistrements DNS pour les points d'entrée. Jusqu'ici, seul
ingress-nginx était installé, à la main, par `scripts/kind-up.sh`. Une plateforme multi-cluster attend
que ces add-ons soient versionnés, épinglés, réconciliés et identiques d'un cluster à l'autre, aux
différences d'environnement près (fournisseur DNS, émetteur de certificats).

Le projet ingress-nginx a été retiré par la communauté Kubernetes (fin de maintenance en mars 2026) ;
le reprendre tel quel en GitOps reviendrait à industrialiser un composant sans correctifs de sécurité.

## Décision

- Un **AppProject `platform`** distinct de `shopflow` : il peut créer les ressources cluster dont les
  add-ons ont besoin (CRD, RBAC cluster, webhooks, `APIService`, `ClusterIssuer`), listées une à une,
  mais seulement depuis les dépôts de charts déclarés et dans les namespaces des add-ons.
- Un **ApplicationSet `platform-addons`** en matrice *clusters × add-ons* : les add-ons sont découverts
  dans `deploy/platform/addons/*/addon.yaml` (chart, version épinglée, namespace) ; chaque cluster porte
  un **profil** (`local` pour kind, `aws` à venir) qui sélectionne `values-<profil>.yaml` et
  `manifests/<profil>/`.
- Des **Applications multi-sources** : chart upstream non vendorisé + valeurs de ce dépôt (`$values`),
  puis manifestes complémentaires optionnels. Mettre à jour un add-on = changer une version dans Git.
- Profil `local` : external-dns avec le fournisseur `inmemory` (aucune zone réelle touchée),
  cert-manager avec une AC interne amorcée par un émetteur auto-signé, metrics-server tolérant les
  certificats auto-signés des kubelets.
- Le contrôleur d'entrée n'est **pas** repris en l'état : sa migration vers Gateway API fait l'objet
  d'un incrément dédié (J30b), avec ses impacts sur kind, Tilt et le chart.

## Conséquences

- La CI installe réellement les add-ons sur kind, à la révision de la PR, et vérifie leur fonction
  (`kubectl top`, émission d'un certificat, calcul d'un enregistrement DNS), pas seulement leur santé.
- Les Applications dépendent de la disponibilité des dépôts de charts upstream ; un miroir OCI interne
  serait la suite logique pour un environnement isolé.
- Le profil `aws` (rôles Pod Identity pour external-dns et cert-manager DNS-01 sur Route53, émetteurs
  Let's Encrypt) reste à livrer (J30c) ; tant qu'il n'existe pas, aucun cluster `aws` n'est déclaré.
