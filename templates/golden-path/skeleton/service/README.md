# ${{ values.name }}

${{ values.description }}

Service créé par le golden path ShopFlow (`templates/golden-path`) : il naît avec ce que la plateforme
exige de tout service, sans rien à configurer de plus.

| Exigence | Où |
| --- | --- |
| Sondes `/healthz` et `/readyz`, arrêt gracieux (readiness coupée avant l'arrêt) | `cmd/app`, `internal/httpapi` |
| Traces, métriques et logs OpenTelemetry (OTLP), logs JSON corrélés aux traces | `internal/telemetry` |
| Image distroless non root, build multi-arch | `Dockerfile` |
| Déploiement GitOps dev → staging → prod, canary en staging et prod | `deploy/helm/values/${{ values.name }}` |
| Fiche Backstage, propriétaire `${{ values.owner }}`, TechDocs | `catalog-info.yaml`, `mkdocs.yml` |

## Lancer en local

```bash
go test ./...
go run ./cmd/app   # puis curl localhost:8080/v1/info
```

## Après la fusion de la PR

- Ajouter `${{ values.name }}` aux matrices des workflows `services.yml`, `container-images.yml` et
  `preview-images.yml` (images signées, SBOM, provenance) ;
- vérifier l'Application `${{ values.name }}-dev` dans Argo CD (créée seule par l'ApplicationSet) ;
- déclarer les SLO du service dans `deploy/observability/slos/`.
