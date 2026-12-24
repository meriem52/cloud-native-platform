# Service `gateway`

Point d'entrée public de ShopFlow, en Go : un reverse proxy léger qui route `/api/<service>/…` vers le
service interne correspondant.

| Préfixe public | Service | Exemple |
| --- | --- | --- |
| `/api/catalog/` | catalog | `GET /api/catalog/v1/products` → `GET /v1/products` |
| `/api/orders/` | orders | `POST /api/orders/v1/orders` → `POST /v1/orders` |
| `/api/inventory/` | inventory | `GET /api/inventory/v1/stock/SKU-1001` |
| `/api/analytics/` | analytics | `GET /api/analytics/v1/analytics/summary` |

## Fonctionnalités

- **Rate limiting** par client (token bucket `golang.org/x/time/rate`), réponse `429` avec `Retry-After`,
  éviction des clients inactifs. La clé est l'IP source : `X-Forwarded-For` est ignoré car il est
  contrôlé par le client tant qu'aucun load balancer de confiance ne le réécrit.
- **Request ID** : `X-Request-ID` conservé s'il est valide (imprimable, 128 caractères max, contre
  l'injection dans les logs), sinon généré ; propagé aux services et renvoyé au client.
- **Timeouts** à chaque étage : connexion upstream 2 s, en-têtes de réponse et contexte de requête
  (`UPSTREAM_TIMEOUT`), `504` si l'upstream est trop lent, `502` s'il est injoignable.
- Corps limité à 1 Mio, en-têtes `X-Forwarded-*` positionnés, pool de connexions keep-alive.
- Arrêt gracieux sur `SIGTERM`.

## Configuration

| Variable | Défaut |
| --- | --- |
| `PORT` | `8080` |
| `CATALOG_URL`, `ORDERS_URL`, `INVENTORY_URL`, `ANALYTICS_URL` | `http://<service>:8080` |
| `RATE_LIMIT_RPS` / `RATE_LIMIT_BURST` | `20` / `40` |
| `UPSTREAM_TIMEOUT` | `5s` |
| `SHUTDOWN_TIMEOUT` | `15s` |

## Tests

```bash
go test -race -cover ./...   # couverture 97 à 100 %
```

## Image de conteneur

Même modèle que `catalog` : binaire statique dans `distroless/static`, utilisateur `nonroot`, version
injectée au build (`--build-arg VERSION=…`).
