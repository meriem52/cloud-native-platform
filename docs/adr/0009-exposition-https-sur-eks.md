# ADR 0009 — Exposition HTTPS sur EKS : AWS Load Balancer Controller, NLB en cibles IP et TLS dans Envoy

- Statut : accepté
- Date : 2026-12-20

## Contexte

Sur EKS, le `Gateway` partagé `shopflow` (ADR 0007) était un Service `LoadBalancer` pris en charge par
le contrôleur de service intégré à Kubernetes : NLB en mode instance (passage par les NodePorts de
tous les nœuds), réglages limités, et aucun listener HTTPS. Les certificats Let's Encrypt et le DNS
public sont en place depuis l'ADR 0008, mais aucun add-on ne les consommait encore.

Il fallait aussi pouvoir déployer un add-on sur un seul profil : le contrôleur AWS n'a pas de sens
sur kind, alors que l'ApplicationSet `platform-addons` installait chaque add-on sur chaque cluster.

## Décision

- **AWS Load Balancer Controller** (chart `eks-charts`, version épinglée) en add-on du seul profil
  `aws`. Il ne traite que les Services qui le demandent (`loadBalancerClass: service.k8s.aws/nlb`) :
  le webhook qui détourne tous les Services `LoadBalancer` et l'IngressClass `alb` sont désactivés,
  Gateway API restant le seul mode d'exposition HTTP. Le certificat de ses webhooks est émis par
  cert-manager, ce qui rend le rendu Helm stable (pas d'AC aléatoire, pas d'écart dans Argo CD).
- **NLB public en cibles IP** devant Envoy : le trafic va directement aux pods Envoy (VPC CNI), avec
  conservation de l'IP du client et répartition inter-zones. Le TLS est terminé par Envoy, pas par
  le NLB : le même `Gateway` et les mêmes `HTTPRoute` qu'en local, et un certificat géré dans le
  cluster plutôt que dans ACM.
- **Listener `https` sans hostname** et certificat **wildcard** Let's Encrypt (DNS-01, émetteur
  `letsencrypt-prod`) couvrant le domaine du cluster et ses sous-domaines. Le `Certificate` est une
  valeur du cluster (`clusters/<cluster>/cert-manager.yaml`, champ `extraObjects` du chart) : les
  manifestes du profil restent sans domaine.
- **Identité AWS** : rôle Pod Identity portant la **politique de référence publiée par le projet
  amont** pour la version déployée, recopiée telle quelle dans le module Terraform
  `load-balancer-controller`. Le module `workload-identity` accepte désormais des politiques gérées
  (`managed_policy_arns`) pour ce cas ; ses statements maison gardent leurs garde-fous.
- **Add-ons par profil** : `addon.yaml` pour tous les profils, `addon.<profil>.yaml` pour un seul. Le
  générateur git de l'ApplicationSet lit les deux motifs, le second utilisant le profil du cluster.

## Conséquences

- La politique IAM du contrôleur est large en lecture (`Describe*` sur `*`, qu'AWS ne permet pas de
  restreindre) ; ses écritures sont conditionnées aux tags `elbv2.k8s.aws/cluster`. Un test
  `terraform test` échoue si une nouvelle version de la politique perd ces conditions. À chaque montée
  de version du chart, il faut remplacer `iam-policy.json` et `controller_version` ; la CI vérifie que
  `controller_version` correspond à l'image rendue.
- Le `Certificate` vit dans `envoy-gateway-system` mais est porté par l'Application cert-manager : à la
  première synchro, il est appliqué dès que l'Application envoy-gateway a créé le namespace (reprise
  automatique d'Argo CD).
- Les services exposent encore leurs `HTTPRoute` sur le listener `http` ; leur passage sur `https` et
  la redirection HTTP vers HTTPS se font avec leur déploiement sur EKS (J30e).
- Le cluster `aws-dev` n'est pas encore enregistré dans Argo CD : le profil `aws` est validé par rendu
  hors cluster, et la génération des Applications propres au profil est vérifiée sur kind sans synchro.
