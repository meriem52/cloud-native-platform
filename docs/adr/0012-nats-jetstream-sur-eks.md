# ADR 0012 — NATS JetStream sur EKS : trois serveurs, volumes EBS et stream répliqué

- Statut : accepté
- Date : 2026-12-23

## Contexte

`orders` et `inventory` échangent leurs événements par NATS JetStream (ADR 0003). Le cluster `aws-dev`
n'avait pas de bus : celui de la boucle de dev est un pod unique sans volume. Les applications y tournent
sur des nœuds Karpenter, souvent Spot et remplacés régulièrement (ADR 0011) : un pod peut disparaître avec
deux minutes de préavis. Enfin, EKS ne sait pas créer de volume EBS sans le driver CSI, qui manquait.

## Décision

- **Add-on GitOps** du profil `aws` avec le chart officiel, dans `shopflow-data`. Le nom du Service est
  celui que les services utilisent déjà en local : aucune adresse propre au cluster.
- **Trois serveurs, un par zone** (`topologySpreadConstraints` avec `minDomains: 3`), PDB à un serveur
  indisponible. Le quorum Raft survit à la perte d'un nœud ou d'une zone.
- **Réplication décidée par le producteur** : `orders` possède le stream (ADR 0003), il en fixe donc le
  nombre de copies avec `NATS_STREAM_REPLICAS` (1 par défaut, 3 sur `aws-dev`).
- **Volumes EBS gp3 chiffrés**, StorageClass `shopflow-data` avec `reclaimPolicy: Retain`. Le driver EBS CSI
  est un add-on managé posé par Terraform, comme le CNI, avec un rôle Pod Identity limité à son contrôleur
  (`AmazonEBSCSIDriverPolicyV2`).
- **Accès par NetworkPolicy** aux seuls pods `orders` et `inventory`.
- **Même version du serveur partout** : compose, Tilt, tests et EKS ; la CI le vérifie.

## Alternatives écartées

| Option | Raison |
| --- | --- |
| Un serveur unique | Coupure à chaque remplacement de nœud, volume lié à une seule zone |
| Service NATS managé (Synadia Cloud) | Dépendance et facturation externes, sortie des événements du VPC |
| SQS / SNS ou MSK | Réécriture des services, perte de la parité avec l'environnement local |
| Contrôleur NACK (streams en CRD) | Un second propriétaire du stream, en conflit avec `orders` |
| Trois copies par défaut | Impossible sur le serveur unique du poste de développement et de la CI |
| Volumes EFS | JetStream déconseille le stockage réseau partagé ; latence et coût supérieurs |

## Conséquences

- Pendant une élection de leader, publications et lectures échouent quelques secondes. L'outbox d'`orders`
  réessaie. Le consommateur d'`inventory`, lui, s'arrêtait définitivement à la première erreur, sans
  que la readiness le montre : il se réabonne désormais.
- Un volume EBS reste dans sa zone : si elle tombe, le serveur attend son retour, les deux autres suffisent.
- Avec `Retain`, les volumes orphelins restent facturés et sont à supprimer à la main.
- NATS n'a ni authentification ni TLS, et le VPC CNI n'applique pas encore les NetworkPolicies (J44) : le bus
  est ouvert à tout pod de `aws-dev` jusque-là. Acceptable pour un environnement de dev, pas pour la prod.
- La CI teste l'add-on sur kind à trois zones avec des volumes locaux ; EBS n'est pas couvert, faute de compte AWS.
