# ADR 0003 — Messagerie asynchrone avec NATS JetStream

- Statut : accepté
- Date : 2026-12-13

## Contexte

La création d'une commande doit déclencher la réservation du stock sans coupler `orders` à la
disponibilité de `inventory`. Il faut une persistance des messages, des accusés explicites et la
possibilité de rejouer, avec une empreinte opérationnelle faible sur Kubernetes.

## Options étudiées

| Option | Pour | Contre |
| --- | --- | --- |
| Kafka | Standard, débit massif, écosystème | Lourd à opérer pour ce volume, coût mémoire |
| RabbitMQ | Mature, routage riche | Rejeu et rétention moins naturels |
| NATS JetStream | Binaire unique, léger, persistance, dédup, consumers durables, KEDA scaler | Écosystème plus petit que Kafka |

## Décision

NATS JetStream, avec :

- un stream par domaine (`ORDERS`), **possédé par le producteur** : les consommateurs ne le déclarent pas,
  ce qui évite les conflits de configuration (rencontrés lors de l'implémentation) ;
- des consumers **durables en pull** (contrôle du débit, scaling horizontal, autoscaling KEDA en J51) ;
- une **déduplication côté serveur** via `Nats-Msg-Id` et des handlers idempotents.

## Conséquences

- Livraison at-least-once de bout en bout ; l'exactly-once est obtenu par idempotence métier.
- Le transactional outbox (J07b) reste nécessaire pour garantir la publication après commit.
