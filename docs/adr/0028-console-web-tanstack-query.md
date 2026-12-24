# ADR 0028 — Console web : React et TanStack Query, servie sur la même origine que l'API

- Statut : accepté
- Date : 2026-12-24

## Contexte

La plateforme n'avait pas d'interface : la démonstration passait par `curl`. Une console doit afficher
des données de quatre services, dont certaines changent de façon asynchrone (la saga confirme une
commande après coup), sans dupliquer de logique de cache ni exposer l'API à d'autres origines.

## Décision

- **React 19, TypeScript strict, Vite** dans `services/web`, et **TanStack Query v5** pour tout l'état
  serveur : clés hiérarchiques, fraîcheur adaptée à chaque donnée, `useQueries` pour les stocks,
  `select` pour joindre le catalogue, `placeholderData` au changement de période, `useMutation` puis
  `invalidateQueries` après une commande, et un `refetchInterval` calculé sur la réponse (relecture
  rapide tant que des commandes attendent la saga).
- Aucun état serveur dupliqué dans un store global ; l'état local se limite au panier et au formulaire.
- **Même origine** : sur Kubernetes, l'HTTPRoute `/` mène à la console et `/api` au gateway (préfixe le
  plus long) ; en développement, Vite relaie `/api`. Ni CORS ni URL d'API dans le bundle.
- Image **nginx-unprivileged** (UID 10001, racine en lecture seule, `/tmp` en emptyDir), CSP stricte,
  cache immuable des fichiers à empreinte, `index.html` jamais mis en cache, repli SPA.
- **Qualité en CI** (`_node-service.yml`) : ESLint (règles TanStack Query et hooks), `tsc`, Vitest avec
  Testing Library et seuils de couverture, `npm audit` des dépendances de production, build ; image
  construite, scannée, signée et attestée comme celles des services.

## Conséquences

- La console n'a pas d'authentification : la plateforme n'en a pas encore. Elle est à placer derrière
  le même mécanisme que l'API (OIDC au niveau du Gateway, par exemple) avant une exposition publique.
- Le graphique est un SVG maison : suffisant ici, à remplacer par une bibliothèque si les vues se
  multiplient.
