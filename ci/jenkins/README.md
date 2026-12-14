# Jenkins

Jenkins complète GitHub Actions : le même monorepo est construit par un **pipeline multibranche**
défini dans le [`Jenkinsfile`](../../Jenkinsfile) à la racine, sur un contrôleur entièrement décrit en
code.

| Fichier | Rôle |
| --- | --- |
| [`Dockerfile`](Dockerfile) | Image du contrôleur : Jenkins LTS (JDK 21), plugins, CLI Docker (compose, buildx) |
| [`plugins.txt`](plugins.txt) | Plugins installés au build par `jenkins-plugin-cli` |
| [`casc/jenkins.yaml`](casc/jenkins.yaml) | Configuration as Code : sécurité, utilisateurs, job multibranche (Job DSL) |
| [`compose.yaml`](compose.yaml) | Lancement local sur <http://localhost:8081> |
| [`shared-library/`](shared-library/README.md) | Bibliothèque partagée : étapes build, scan, promotion, tests |

## Pipeline

Les étapes communes viennent de la [bibliothèque partagée](shared-library/README.md), chargée depuis
la révision construite.

1. **Lint** : tous les hooks pre-commit dans un conteneur `python:3.12-slim`.
2. **Tests** en parallèle, uniquement pour les services modifiés (`when { changeset … }`, tout sur
   `main`) : Go avec race detector et rapports JUnit (`shopflowGoTest`), Python avec ruff, mypy strict
   et pytest.
3. **Build & scan images** : les quatre images en parallèle (`shopflowBuildImage`, refus d'une image
   qui tourne en root), puis scan Trivy bloquant sur les vulnérabilités critiques corrigeables.
4. **Smoke test de bout en bout** sur `main` et les PR : stack `docker compose` et
   `scripts/smoke-test.sh`, logs archivés en cas d'échec.
5. **Release promotion**, uniquement sur un tag `<service>-vX.Y.Z` (les étapes précédentes sont
   sautées) : attente de l'image sur GHCR puis pull request de promotion vers `prod`
   (`shopflowPromote`, identifiant `github-promotion`).

Les outils ne sont jamais installés sur l'agent : chaque étape tourne dans une image épinglée
(`agent { docker { … } }`). Builds concurrents d'une même branche annulés, timeout global,
rotation des builds, nettoyage du workspace.

## Démarrage local

```bash
export JENKINS_ADMIN_PASSWORD="$(openssl rand -hex 16)"
export DOCKER_GID="$(stat -c %g /var/run/docker.sock)"
docker compose -f ci/jenkins/compose.yaml up -d --build
# http://localhost:8081, utilisateur admin, puis job « ShopFlow » > Scan Multibranch Pipeline Now
```

## Sécurité

- Aucun assistant de démarrage, aucun compte anonyme : accès en lecture réservé aux utilisateurs
  authentifiés (matrix auth), administration réservée à `admin`, protection CSRF active.
- Mot de passe administrateur injecté par variable d'environnement, jamais versionné.
- Le socket Docker monté en local donne un accès équivalent à root sur l'hôte : réservé au poste de
  développement. Sur Kubernetes, les agents seront des pods éphémères sans privilèges (J19b, J45b).

## Vérification en CI

Le workflow GitHub Actions `Jenkins` construit le contrôleur, vérifie que l'accès anonyme est refusé,
que JCasC a bien créé le job multibranche, valide les `Jenkinsfile` avec le linter déclaratif de
Jenkins (`/pipeline-model-converter/validate`), puis exécute le selftest de la bibliothèque partagée
sur ce contrôleur. Le job « Shared library tests » lance les tests unitaires Groovy et les tests
d'intégration de `promote.sh`.

## Jenkins sur Kubernetes (chart Helm officiel)

[`kubernetes/values.yaml`](kubernetes/values.yaml) déploie le même modèle « as code » sur un cluster :

- contrôleur sans exécuteur, configuré uniquement par JCasC en ConfigMaps (rechargées à chaud par
  le sidecar), mot de passe admin lu dans un Secret créé hors chart ;
- **agents éphémères** : pod templates `go` et `python` (non-root, seccomp, ressources bornées),
  un pod par branche parallèle du pipeline, détruit à la fin ;
- job multibranche `shopflow-k8s` qui exécute [`kubernetes/Jenkinsfile`](kubernetes/Jenkinsfile) ;
- NetworkPolicy : seuls les pods agents étiquetés peuvent joindre le contrôleur.

```bash
kubectl create namespace jenkins
kubectl -n jenkins create secret generic jenkins-admin \
  --from-literal=jenkins-admin-user=admin --from-literal=jenkins-admin-password="$(openssl rand -base64 24)"
helm repo add jenkins https://charts.jenkins.io
helm upgrade --install jenkins jenkins/jenkins --version 5.15.9 -n jenkins -f ci/jenkins/kubernetes/values.yaml
```

En CI, le job « Jenkins on kind » installe le chart, vérifie JCasC puis lance un vrai build de la
branche sur des agents Kubernetes et exige `SUCCESS`.
