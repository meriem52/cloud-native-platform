# Console `web`

Interface de ShopFlow en **React 19** et **TanStack Query v5**, écrite en TypeScript strict et
construite par Vite. Elle consomme les API du gateway (`/api/…`) servies sur la même origine.

## Ce que montre la console

- **Indicateurs** (service analytics, DuckDB) : chiffre d'affaires, commandes par issue de la saga,
  panier moyen, taux de rejet.
- **Ventes par jour** sur 7, 14 ou 30 jours (histogramme SVG, sans bibliothèque de graphiques).
- **Meilleures ventes** : quantités d'analytics jointes aux noms du catalogue.
- **Catalogue** avec le stock disponible de chaque produit (inventory) et un panier qui passe la
  commande (orders).

## TanStack Query

| Besoin | Mise en œuvre (`src/queries.ts`) |
| --- | --- |
| Clés de cache hiérarchiques | `["analytics", "daily", 14]`, `["inventory", "stock", sku]`… |
| Fraîcheur selon la donnée | catalogue 5 min sans refetch au focus, stock 10 s, analytics 30 s |
| Saga asynchrone | la synthèse est relue toutes les 2 s tant que des commandes sont en attente, puis toutes les 30 s (`refetchInterval` calculé sur la réponse) |
| Requêtes parallèles | un stock par produit avec `useQueries` |
| Transformation | `select` construit l'index SKU → nom à partir du catalogue en cache |
| Changement de période sans clignotement | `placeholderData` garde le graphique précédent |
| Écriture | `useMutation` pour la commande, puis `invalidateQueries` sur `["analytics"]` et les stocks touchés |
| Erreurs | pas de nouvel essai sur une 4xx, trois sur une 5xx ou une coupure réseau ; bouton « Réessayer » |

## Déploiement

Image `nginx-unprivileged` (UID 10001, racine en lecture seule, écritures dans `/tmp`) avec CSP
stricte, cache d'un an sur les fichiers à empreinte et `no-cache` sur `index.html`. Sur Kubernetes,
la route HTTP `/` du Gateway mène à la console et `/api` au gateway ShopFlow (le préfixe le plus
long l'emporte) : une seule origine, donc ni CORS ni configuration d'URL dans le bundle.

## Développement

```bash
npm ci
npm run dev          # http://localhost:5173, /api relayé vers http://localhost:8080 (tilt up ou docker compose)
npm run lint && npm run typecheck
npm run test:coverage
npm run build
```

`SHOPFLOW_API` change la cible du relais (`SHOPFLOW_API=http://localhost npm run dev` pour passer
par le Gateway de kind). Les tests (Vitest, Testing Library) simulent les API avec un `fetch`
factice : 100 % des lignes couvertes, seuils imposés en CI.
