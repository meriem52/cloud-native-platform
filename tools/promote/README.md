# Promotion GitOps des images

`promote.py` modifie les valeurs Helm suivies par Argo CD (`deploy/helm/values/<service>/values-<env>.yaml`)
en préservant commentaires et ordre des clés. Le workflow [`Promotion`](../../.github/workflows/promote.yml)
l'utilise pour ouvrir des pull requests, jamais pour pousser sur `main`.

| Déclencheur | Effet |
| --- | --- |
| Images publiées sur `main` | PR `promote/dev` : `dev` pointe sur `sha-<commit>` pour les services reconstruits |
| `workflow_dispatch` | PR `promote/prod-<run>` : `prod` reçoit exactement les tags validés en `dev` |

Garde-fous : seuls les tags immuables `sha-<40 hex>` ou `X.Y.Z` sont acceptés (`latest`, `main` refusés),
un digest épinglé est retiré pour éviter qu'il masque le tag, et la promotion vers prod échoue si `dev`
n'a pas de tag.

```bash
python tools/promote/promote.py set-tag --env dev --tag sha-<commit> catalog orders
python tools/promote/promote.py copy --from dev --to prod
```

Note : les PR ouvertes avec `GITHUB_TOKEN` ne déclenchent pas d'autres workflows ; pour que la CI
tourne sur ces PR, fournir le jeton d'une GitHub App via `create-pull-request` (`token:`).
