# ADR 0005 — Bibliothèque partagée Jenkins et promotion déclenchée par tag

- Statut : accepté
- Date : 2026-12-14

## Contexte

Le `Jenkinsfile` racine dupliquait la logique de test Go, de build et de contrôle des images, et la
promotion GitOps (J29) n'existait que côté GitHub Actions. Une organisation qui exploite Jenkins attend
des étapes réutilisables, versionnées et testées, ainsi qu'un chemin de promotion qui ne dépende pas
de GitHub Actions.

Trois façons de charger une bibliothèque partagée existent : bibliothèque globale de confiance
déclarée dans JCasC (code hors bac à sable, version fixée par le contrôleur), dépôt séparé, ou
chargement dynamique depuis la révision construite (`library` + `legacySCM(scm)`).

## Décision

- La bibliothèque vit dans le monorepo, sous `ci/jenkins/shared-library` (`vars/`, `src/`,
  `resources/`), et chaque pipeline la charge **depuis la même révision** que son `Jenkinsfile`
  (`libraryPath`). Une PR qui modifie la bibliothèque est construite avec sa propre version.
- Conséquence assumée : le code est **non approuvé** et s'exécute dans le bac à sable script-security.
  Aucune branche ne peut ainsi exécuter du code arbitraire sur le contrôleur. Les classes restent
  simples (pas d'exception personnalisée, pas de `Matcher` conservé) et la logique lourde est dans un
  script shell versionné en ressource (`promote.sh`).
- Trois niveaux de tests : classes `src/` en JUnit compilées avec Groovy 2.4 (version de Jenkins) et
  compilation des `vars/` ; tests d'intégration de `promote.sh` contre un dépôt Git local, un faux
  GitHub et un faux registre ; selftest exécuté par un vrai contrôleur Jenkins en CI.
- Un tag de release `<service>-vX.Y.Z` (release-please) est découvert par le job multibranche et
  déclenche **uniquement** la promotion : attente de l'image publiée sur GHCR, puis pull request qui
  pointe `prod` sur cette version. Jamais de push sur `main` : la revue de la PR reste le contrôle.

## Conséquences

- Deux chemins de promotion coexistent (GitHub Actions pour `dev` et le `workflow_dispatch` vers prod,
  Jenkins sur tag) ; ils partagent `tools/promote/promote.py` et produisent des PR de même forme.
- Le pipeline de promotion a besoin d'un identifiant `github-promotion` (jeton à portée `contents` et
  `pull-requests` sur ce seul dépôt, idéalement une GitHub App), fourni hors Git (J45b : External Secrets).
- Si la bibliothèque devait servir plusieurs dépôts, elle serait extraite dans un dépôt dédié et
  déclarée comme bibliothèque globale à version épinglée ; la décision serait alors révisée.
