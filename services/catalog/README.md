# Service `catalog`

API REST du catalogue produits de ShopFlow, écrite en Go (bibliothèque standard uniquement).

## Endpoints

| Méthode | Chemin | Description |
| --- | --- | --- |
| GET | `/healthz` | Liveness probe |
| GET | `/readyz` | Readiness probe (503 pendant l'arrêt gracieux) |
| GET | `/v1/products` | Liste des produits |
| GET | `/v1/products/{sku}` | Détail d'un produit |
| POST | `/v1/products` | Création d'un produit (validation, 409 si SKU existant) |

## Configuration (variables d'environnement)

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `PORT` | `8080` | Port HTTP |
| `LOG_LEVEL` | `info` | `debug`, `info`, `warn`, `error` |
| `SHUTDOWN_TIMEOUT` | `15s` | Délai maximal d'arrêt gracieux |

## Choix techniques

- Logs JSON structurés (`log/slog`) avec `request_id` propagé.
- Arrêt gracieux sur `SIGTERM` : la readiness passe à 503 avant la fermeture du serveur, pour que
  Kubernetes retire le pod des endpoints sans couper de requêtes.
- Timeouts serveur explicites et taille de corps limitée (1 Mio) contre les clients lents ou abusifs.
- Stockage derrière une interface `Repository` : implémentation mémoire aujourd'hui, PostgreSQL ensuite.

## Développement

```bash
go test -race -cover ./...
go run ./cmd/catalog
curl localhost:8080/v1/products
```

## Image de conteneur

Build multi-stage : compilation statique (`CGO_ENABLED=0`, `-trimpath`, symboles retirés) puis image
`distroless/static` exécutée en utilisateur `nonroot`, sans shell ni gestionnaire de paquets (~15 Mo).

```bash
docker build -t shopflow/catalog:dev --build-arg VERSION=0.1.0 .
```
