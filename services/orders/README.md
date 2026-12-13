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

## Configuration

Mêmes variables que les autres services Go : `PORT`, `LOG_LEVEL`, `SHUTDOWN_TIMEOUT`.

## Développement

```bash
go test -race -cover ./...
go run ./cmd/orders
curl -X POST localhost:8080/v1/orders -d '{"customer_id":"c1","currency":"EUR","items":[{"sku":"SKU-1001","quantity":1,"unit_price_cents":8900}]}'
```
