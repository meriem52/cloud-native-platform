# Catalogue des événements

Bus : **NATS JetStream**, stream `ORDERS` (sujets `orders.>`, stockage fichier, rétention 7 jours,
fenêtre de déduplication 2 minutes ; trois copies sur EKS, une ailleurs). Le stream appartient à son producteur, le service `orders`, qui le
déclare au démarrage. Les consommateurs ne font que s'y abonner.

Enveloppe commune, inspirée de CloudEvents 1.0 :

```json
{
  "id": "cf99fe9e-3739-4721-80c7-0b4a95031dd8",
  "type": "shopflow.order.created.v1",
  "source": "orders",
  "time": "2026-12-13T12:45:54.180069Z",
  "specversion": "1.0",
  "data": {}
}
```

| Sujet | Type | Producteur | Consommateurs | Contenu de `data` |
| --- | --- | --- | --- | --- |
| `orders.created` | `shopflow.order.created.v1` | orders | inventory (durable `inventory-order-created`), analytics (consumer ordonné, rejeu) | `order_id`, `customer_id`, `total_cents`, `currency`, `items[{sku, quantity}]` |
| `orders.inventory.reserved` | — | inventory | orders (durable `orders-inventory-results`), analytics | `order_id`, `lines{sku: qty}`, `time` |
| `orders.inventory.rejected` | — | inventory | orders (durable `orders-inventory-results`), analytics | `order_id`, `reason` (`insufficient_stock`, `unknown_sku`), détails |

## Garanties de livraison

- **Publication** : accusé de réception JetStream attendu ; en-tête `Nats-Msg-Id` égal à l'identifiant
  métier, donc un retry du producteur dans la fenêtre de 2 minutes n'est stocké qu'une fois.
- **Consommation** : at-least-once (ack explicite, `max_deliver=10`, `ack_wait=30s`). Les handlers sont
  idempotents (réservation indexée par `order_id`).
- **Perte d'un serveur NATS** : `orders` réessaie depuis l'outbox et les consommateurs se réabonnent, le temps
  que le cluster élise un nouveau leader (quelques secondes).
- **Messages invalides** : `term` (pas de redélivraison inutile) ; erreurs transitoires : `nak` avec délai.
- **Transactional outbox** : `orders` écrit la commande et l'événement dans la même transaction
  PostgreSQL (table `outbox`). Un relais publie les lignes en attente (`FOR UPDATE SKIP LOCKED`, donc
  plusieurs réplicas possibles) et les marque publiées. Si NATS est indisponible, rien n'est perdu :
  l'événement reste en attente et part au retour du broker.

## Saga de commande

```mermaid
sequenceDiagram
  participant C as Client
  participant O as orders
  participant DB as PostgreSQL
  participant N as NATS JetStream
  participant I as inventory
  C->>O: POST /v1/orders
  O->>DB: INSERT order + outbox (1 transaction)
  O-->>C: 201 PENDING
  O->>N: relais outbox : orders.created
  N->>I: OrderCreated
  I->>I: réservation tout-ou-rien (idempotente)
  I->>N: orders.inventory.reserved / rejected
  N->>O: résultat
  O->>DB: PENDING -> CONFIRMED / REJECTED (verrou de ligne)
```

Transitions autorisées : `PENDING -> CONFIRMED` et `PENDING -> REJECTED`. Réappliquer le même statut est
accepté (redélivraison), un résultat contradictoire est rejeté et journalisé.

## Évolution des schémas

Le type porte une version (`.v1`). Un changement incompatible crée un nouveau type `.v2`, publié en
parallèle le temps que les consommateurs migrent.
