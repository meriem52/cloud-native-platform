# Catalogue des événements

Bus : **NATS JetStream**, stream `ORDERS` (sujets `orders.>`, stockage fichier, rétention 7 jours,
fenêtre de déduplication 2 minutes). Le stream appartient à son producteur, le service `orders`, qui le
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
| `orders.created` | `shopflow.order.created.v1` | orders | inventory (durable `inventory-order-created`) | `order_id`, `customer_id`, `total_cents`, `currency`, `items[{sku, quantity}]` |
| `orders.inventory.reserved` | — | inventory | orders (J07b) | `order_id`, `lines{sku: qty}`, `time` |
| `orders.inventory.rejected` | — | inventory | orders (J07b) | `order_id`, `reason` (`insufficient_stock`, `unknown_sku`), détails |

## Garanties de livraison

- **Publication** : accusé de réception JetStream attendu ; en-tête `Nats-Msg-Id` égal à l'identifiant
  métier, donc un retry du producteur dans la fenêtre de 2 minutes n'est stocké qu'une fois.
- **Consommation** : at-least-once (ack explicite, `max_deliver=10`, `ack_wait=30s`). Les handlers sont
  idempotents (réservation indexée par `order_id`).
- **Messages invalides** : `term` (pas de redélivraison inutile) ; erreurs transitoires : `nak` avec délai.
- **Limite connue** : sans outbox, une commande peut être enregistrée sans que l'événement soit publié si
  NATS est indisponible à ce moment précis. Corrigé par le pattern transactional outbox (J07b).

## Évolution des schémas

Le type porte une version (`.v1`). Un changement incompatible crée un nouveau type `.v2`, publié en
parallèle le temps que les consommateurs migrent.
