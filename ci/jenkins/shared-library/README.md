# Bibliothèque partagée Jenkins `shopflow`

Étapes de pipeline réutilisables pour le monorepo : tests Go, build et scan des images, promotion
GitOps. Les pipelines la chargent depuis la révision qu'ils construisent (voir
[ADR 0005](../../../docs/adr/0005-bibliotheque-partagee-jenkins.md)) :

```groovy
library(identifier: 'shopflow@current', retriever: legacySCM(scm: scm, libraryPath: 'ci/jenkins/shared-library/'))
```

## Étapes (`vars/`)

| Étape | Rôle |
| --- | --- |
| `shopflowGoTest()` | gofmt, `go vet`, tests avec race detector, couverture, rapport JUnit |
| `shopflowBuildImage(service:, tag:)` | `docker build` du service et refus d'une image qui tourne en root ; renvoie la référence |
| `shopflowScanImage(image:, severity:, failOnFindings:)` | Trivy épinglé, vulnérabilités corrigeables, rapport JSON archivé |
| `shopflowRelease(tag:, services:)` | Analyse un tag release-please `<service>-vX.Y.Z` ; `null` si ce n'est pas une release de service |
| `shopflowPromote(environment:, tag:, services:, …)` | Met à jour `values-<env>.yaml`, pousse `promote/<env>-<services>-<tag>` et ouvre la PR |

Les classes de `src/io/shopflow/ci` portent la logique pure (`ReleaseTag`, `PromotionRequest` : règles
de tags immuables, branche et titre déterministes). `resources/io/shopflow/ci/promote.sh` fait le
travail Git et API : clone de `main` dans un répertoire temporaire, `tools/promote/promote.py`, push de
la branche de promotion, création de la PR (ou reprise de la PR existante en cas de relance).

## Pipeline de promotion par tag

Le job multibranche découvre les tags (`gitTagDiscovery`) et construit ceux de moins de trois jours
(`basic-branch-build-strategies`). Sur un tag `orders-v1.4.0`, le `Jenkinsfile` racine saute la CI et :

1. `shopflowRelease()` identifie le service et la version ;
2. `shopflowPromote` attend que `ghcr.io/<owner>/shopflow-orders:1.4.0` existe (API OCI, jeton anonyme),
   puis ouvre la PR `chore(release): promote orders 1.4.0 to prod` ;
3. après revue et merge, Argo CD synchronise `orders-prod` (synchro manuelle en prod).

Une relance est idempotente : même branche, PR existante retrouvée, aucun changement si prod utilise
déjà la version. L'identifiant Jenkins `github-promotion` (type « username with password », mot de
passe = jeton GitHub limité à `contents:write` et `pull-requests:write`) est créé hors Git ; le jeton
passe par un helper d'identifiants Git et n'est jamais écrit sur disque ni dans une URL.

## Tests

```bash
cd ci/jenkins/shared-library
gradle check                          # JUnit sur src/ (Groovy 2.4 comme Jenkins) + compilation de vars/
bash test/promote/promote_test.sh     # promote.sh : Git local, faux GitHub, faux registre
```

En CI, le workflow `Jenkins` lance aussi [`test/selftest.Jenkinsfile`](test/selftest.Jenkinsfile) sur
un vrai contrôleur (job `shopflow-library-selftest`, créé par JCasC) : bac à sable script-security,
promotion vers un dépôt Git local, build et scan Trivy d'une image.
