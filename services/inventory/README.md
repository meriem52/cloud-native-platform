# Service `inventory`

Gestion des stocks et des réservations de ShopFlow, en Python 3.12 avec FastAPI.

## Endpoints

| Méthode | Chemin | Description |
| --- | --- | --- |
| GET | `/v1/stock/{sku}` | Niveau de stock (`on_hand`, `reserved`, `available`) |
| PUT | `/v1/stock/{sku}` | Définit le stock physique (refusé s'il passe sous le réservé) |
| POST | `/v1/reservations` | Réserve toutes les lignes d'une commande, ou aucune (409 avec le détail des manques) |
| DELETE | `/v1/reservations/{order_id}` | Libère une réservation (annulation de commande) |
| GET | `/healthz`, `/readyz` | Probes Kubernetes |

La documentation interactive OpenAPI est servie sur `/docs`.

## Garanties

- **Tout ou rien** : une réservation ne modifie le stock que si toutes les lignes sont disponibles.
- **Idempotence** : rejouer la même réservation (même `order_id`) renvoie `200` sans réserver deux fois,
  ce qui rend sûrs les retries et la consommation d'événements « at-least-once » (phase J07).
- **Concurrence** : opérations protégées par un verrou, aucune survente possible en mémoire partagée.

## Consommation d'événements

Quand `INVENTORY_NATS_URL` est défini, le service s'abonne à `orders.created` avec le consumer durable
`inventory-order-created` (pull, ack explicite). Chaque commande est réservée puis un événement
`orders.inventory.reserved` ou `orders.inventory.rejected` est publié. Les messages invalides sont
terminés (`term`), les erreurs transitoires renvoyées avec délai (`nak`). Le consumer attend que le stream
existe : c'est le producteur qui le déclare. Après une erreur du broker (ex. élection de leader), il se réabonne
seul, avec un délai croissant. La readiness passe à 503 si la connexion NATS est perdue.

## Configuration

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `INVENTORY_PORT` | `8080` | Port HTTP |
| `INVENTORY_LOG_LEVEL` | `info` | Niveau de log uvicorn |
| `INVENTORY_SEED_DEMO_DATA` | `true` | Charge un stock de démonstration |
| `INVENTORY_NATS_URL` | vide | `nats://nats:4222` ; active la consommation d'événements |

## Qualité

`ruff` (lint + format, règles de sécurité Bandit incluses), `mypy --strict` et `pytest` avec couverture
(92 %, tests d'intégration NATS inclus quand `NATS_URL` est défini).

```bash
python -m venv .venv && . .venv/bin/activate
pip install -e ".[dev]"
ruff check . && ruff format --check . && mypy src && pytest --cov=inventory
python -m inventory.main
```

## Image de conteneur

Build multi-stage : dépendances installées dans un virtualenv à l'étape de build, recopié seul dans une
image `python:3.12-slim` exécutée avec l'UID 10001 (aucun compilateur ni cache pip dans l'image finale).
