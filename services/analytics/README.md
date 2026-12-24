# Service `analytics`

Analyse des commandes de ShopFlow, en Python 3.12 avec FastAPI et **DuckDB** (moteur SQL analytique
embarqué, sans serveur). Le service est en lecture seule : il projette le stream d'événements `ORDERS`
dans des tables DuckDB et répond par des agrégats SQL.

## Endpoints

| Méthode | Chemin | Description |
| --- | --- | --- |
| GET | `/v1/analytics/summary` | Commandes, réservées, rejetées, en attente, chiffre d'affaires, panier moyen, taux de rejet |
| GET | `/v1/analytics/daily?days=14` | Commandes et chiffre d'affaires par jour (1 à 90 jours, jours vides inclus) |
| GET | `/v1/analytics/top-products?limit=5` | Produits les plus vendus (quantités réservées) |
| GET | `/v1/analytics/rejections` | Rejets par motif (`insufficient_stock`, `unknown_sku`) |
| GET | `/healthz`, `/readyz` | Probes Kubernetes |

La documentation interactive OpenAPI est servie sur `/docs`. Le gateway expose ces routes sous
`/api/analytics/…`.

## Projection du stream (ADR 0027)

- **Source de vérité** : le stream JetStream `ORDERS` (rétention 7 jours). Au démarrage, un consumer
  **ordonné et éphémère** rejoue le stream depuis le premier message puis suit les nouveaux.
  Aucun consumer durable, aucun volume : chaque réplique reconstruit sa base DuckDB en mémoire.
- **Événements lus** : `orders.created` (commande, montant, lignes), `orders.inventory.reserved` et
  `orders.inventory.rejected` (issue de la saga). Les autres sujets du stream sont ignorés.
- **Idempotence** : chaque événement est un upsert par identifiant de commande, rejouer le stream
  donne le même état.
- **Readiness** : 503 tant que le rejeu n'est pas terminé (des chiffres partiels seraient faux, pas
  seulement en retard), puis 503 si la connexion NATS est perdue.
- **Chiffre d'affaires** : seules les commandes réservées comptent ; une commande sans issue est
  « en attente ».

## Configuration

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `ANALYTICS_PORT` | `8080` | Port HTTP |
| `ANALYTICS_NATS_URL` | vide | `nats://nats:4222` ; active la projection du stream |
| `ANALYTICS_STREAM_NAME` | `ORDERS` | Stream rejoué |
| `ANALYTICS_DATABASE` | `:memory:` | Fichier DuckDB (en mémoire par défaut) |
| `ANALYTICS_MEMORY_LIMIT` | `256MB` | Mémoire maximale de DuckDB, sous la limite du conteneur |
| `ANALYTICS_THREADS` | `2` | Threads de DuckDB |
| `ANALYTICS_TEMP_DIRECTORY` | `/tmp/duckdb` | Débordement sur disque des requêtes plus grosses que la mémoire |
| `ANALYTICS_SEED_DEMO_DATA` | `false` | 120 commandes de démonstration (exécution locale sans NATS) |

## Qualité

`ruff`, `mypy --strict` et `pytest` avec couverture (94 %, tests d'intégration NATS inclus quand
`NATS_URL` est défini : rejeu de l'historique puis suivi des nouveaux événements).

```bash
python -m venv .venv && . .venv/bin/activate
pip install -e ".[dev]"
ruff check . && ruff format --check . && mypy src && pytest --cov=analytics
ANALYTICS_SEED_DEMO_DATA=true python -m analytics.main
```
