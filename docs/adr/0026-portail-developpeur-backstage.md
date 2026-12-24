# ADR 0026 — Portail développeur : catalogue Backstage, TechDocs et golden path

- Statut : accepté
- Date : 2026-12-24

## Contexte

Savoir qui possède un service, quelles API il expose, de quoi il dépend et où sont sa documentation, ses
tableaux de bord et son déploiement demandait de lire le dépôt. Créer un service demandait de copier un
service existant et d'en retirer le spécifique, avec le risque d'oublier une exigence de la plateforme.

## Décision

- **Catalogue as code** : `catalog-info.yaml` à la racine (domaine, système, équipes, ressources, API
  OpenAPI et événements, Location) et un `Component` par service, avec les annotations qui relient la
  fiche à GitHub, Argo CD (`argocd/app-selector`), Kubernetes, Grafana, Prometheus et TechDocs.
- **TechDocs** : site du système (`mkdocs.yml` racine : architecture, ADR, runbooks, démonstration) et
  site par service dont l'accueil inclut le README (source unique).
- **Golden path** `templates/golden-path` (Scaffolder `v1beta3`) : service Go avec sondes, arrêt gracieux,
  OpenTelemetry, image distroless non root, valeurs de déploiement dev, staging et prod (canary), labels de
  coûts, fiche catalogue et TechDocs, livré par PR puis enregistré dans le catalogue.
- **Vérifié sans instance Backstage** : `tools/backstage/validate_catalog.py` (forme des entités, relations
  résolues, annotations, fichiers référencés), `mkdocs build --strict` de chaque site, et
  `scripts/golden-path-test.sh` qui rend le gabarit, compile, teste, vérifie `go mod tidy`, rend le chart
  et construit l'image.

## Conséquences

- L'instance Backstage elle-même (hébergement, authentification GitHub, plugins Argo CD et Kubernetes)
  n'est pas déployée : le dépôt est prêt à être importé par une instance existante.
- Après la PR du golden path, le service doit encore être ajouté aux matrices statiques de la CI
  (`services.yml`, `container-images.yml`) : la checklist du README généré le rappelle.
