# Service `orders`

Gestion des commandes ShopFlow, en Go. Le contrat d'API est décrit en OpenAPI 3.1 dans
[`api/openapi.yaml`](api/openapi.yaml) et vérifié en CI (lint Spectral).

## Endpoints

| Méthode | Chemin | Description |
| --- | --- | --- |
| POST | `/v1/orders` | Crée une commande `PENDING` et calcule son total |
| GET | `/v1/orders/{id}` | Détail d'une commande |
| GET | `/v1/orders?customer_id=…` | Commandes d'un client, de la plus récente à la plus ancienne |
| GET | `/healthz`, `/readyz` | Probes Kubernetes |

Les erreurs de validation renvoient `422` avec la liste complète des problèmes :

```json
{"error": "validation failed", "details": ["customer_id is required", "at least one item is required"]}
```

## Règles métier

- 1 à 50 lignes par commande, SKU unique par ligne, quantité entre 1 et 1000, prix strictement positif.
- Montants en centimes (`int64`) pour éviter les erreurs d'arrondi des flottants.
- Identifiants UUID v4 générés avec `crypto/rand`.

## Persistance

- PostgreSQL via `pgx/v5` (pool de connexions), activé dès que `DATABASE_URL` est défini ; sinon stockage
  en mémoire pour le développement.
- Migrations versionnées (`internal/postgres/migrations`) embarquées dans le binaire avec `go:embed` et
  appliquées au démarrage par `golang-migrate` (idempotent).
- Une commande et ses lignes sont écrites dans **une seule transaction** (lignes insérées via `COPY`),
  contraintes d'intégrité en base (`CHECK`, `UNIQUE (order_id, sku)`, clé étrangère `ON DELETE CASCADE`).
- Lecture en une requête (`json_agg`) pour éviter le problème N+1, index `(customer_id, created_at DESC)`.
- La readiness probe vérifie la connexion à la base (`Ping`, timeout 2 s).

## Événements

Le service est le producteur du stream `ORDERS` et pilote la **saga de commande** (voir le
[catalogue des événements](../../docs/events/README.md)) :

- `orders.created` est écrit dans la table `outbox` **dans la même transaction** que la commande, puis
  publié par un relais (`FOR UPDATE SKIP LOCKED`, déduplication par `Nats-Msg-Id`). Aucune perte si NATS
  est indisponible.
- Le consumer durable `orders-inventory-results` applique `orders.inventory.reserved` ou `rejected` :
  la commande passe à `CONFIRMED` ou `REJECTED` (transition contrôlée sous verrou de ligne, idempotente).
- Sans base de données (mode mémoire), l'événement est publié directement après l'écriture.

## Configuration

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `PORT` | `8080` | Port HTTP |
| `LOG_LEVEL` | `info` | Niveau de log |
| `SHUTDOWN_TIMEOUT` | `15s` | Délai d'arrêt gracieux |
| `DATABASE_URL` | vide | `postgres://user:pass@host:5432/orders?sslmode=require` |
| `NATS_URL` | vide | `nats://nats:4222` ; active la publication d'événements |
| `NATS_STREAM_REPLICAS` | `1` | Copies du stream `ORDERS` : 1, 3 ou 5, au plus le nombre de serveurs NATS |

## Tests

```bash
go test -race -cover ./...                                  # tests unitaires
go test -tags integration -count=1 ./internal/...  # PostgreSQL 17 et NATS réels via testcontainers
```

## Développement

```bash
go run ./cmd/orders
curl -X POST localhost:8080/v1/orders -d '{"customer_id":"c1","currency":"EUR","items":[{"sku":"SKU-1001","quantity":1,"unit_price_cents":8900}]}'
```

## Image de conteneur

Même modèle que `catalog` : binaire statique dans `distroless/static`, utilisateur `nonroot`, version
injectée au build (`--build-arg VERSION=…`).
