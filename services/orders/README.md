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

Après l'enregistrement d'une commande, le service publie `orders.created` sur NATS JetStream (voir le
[catalogue des événements](../../docs/events/README.md)). Le stream `ORDERS` est déclaré par ce service au
démarrage. L'identifiant de commande sert de `Nats-Msg-Id` pour dédupliquer les retries. Un échec de
publication est journalisé sans faire échouer la requête ; l'outbox transactionnel (J07b) fermera cette
fenêtre.

## Configuration

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `PORT` | `8080` | Port HTTP |
| `LOG_LEVEL` | `info` | Niveau de log |
| `SHUTDOWN_TIMEOUT` | `15s` | Délai d'arrêt gracieux |
| `DATABASE_URL` | vide | `postgres://user:pass@host:5432/orders?sslmode=require` |
| `NATS_URL` | vide | `nats://nats:4222` ; active la publication d'événements |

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
