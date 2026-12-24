# ADR 0019 — Autoscaling sur événements (KEDA) et consolidation Karpenter

- Statut : accepté
- Date : 2026-12-24

## Contexte

`inventory` consomme le stream `ORDERS` (consommateur durable `inventory-order-created`). Un HPA sur le CPU
réagit mal à ce travail : un pic de commandes remplit la file bien avant que le CPU des consommateurs ne
monte, et la réservation de stock prend du retard. Côté nœuds, Karpenter consolidait à toute heure, y
compris en pleine journée, au prix d'évictions inutiles.

## Décision

**KEDA** (add-on `keda`, chart 2.21.2) sur tous les profils.

- Le chart rend un `ScaledObject` (`keda.enabled`) à la place du HPA : déclencheur CPU, plus, si
  `keda.natsJetStream.enabled`, le déclencheur `nats-jetstream` sur le retard du consommateur
  (`lagThreshold` 50 messages par réplica, lu sur le port de supervision 8222).
- Activé pour `inventory` en dev (1 à 3 réplicas) et en prod (3 à 12). La NetworkPolicy de NATS sur EKS
  n'ouvre le port 8222 qu'à l'opérateur KEDA.
- Alertes : scaler en erreur (`KedaScalerErrors`) et retard durable (`ShopflowConsumerLagHigh`).

**Karpenter** : consolidation `WhenEmptyOrUnderutilized` conservée, un nœud à la fois, et **aucune
consolidation pour sous-utilisation de 8 h à 18 h en semaine** (budget planifié) ; les nœuds vides ou dérivés
restent remplacés à toute heure.

## Conséquences

- `minReplicas` reste ≥ 1 : pas de mise à zéro, la latence du premier message primerait sur l'économie.
- Si KEDA tombe, le HPA qu'il a créé garde sa dernière configuration ; seuls les déclencheurs externes
  se figent.
- La consolidation de nuit concentre les évictions hors des heures ouvrées : les PDB des services
  (`maxUnavailable: 1`) restent la limite.
