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

## Pipeline

1. **Lint** : tous les hooks pre-commit dans un conteneur `python:3.12-slim`.
2. **Tests** en parallèle, uniquement pour les services modifiés (`when { changeset … }`, tout sur
   `main`) : Go avec race detector et rapports JUnit, Python avec ruff, mypy strict et pytest.
3. **Build images** : les quatre images en parallèle, avec refus d'une image qui tourne en root.
4. **Smoke test de bout en bout** sur `main` et les PR : stack `docker compose` et
   `scripts/smoke-test.sh`, logs archivés en cas d'échec.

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
que JCasC a bien créé le job multibranche, puis valide le `Jenkinsfile` avec le linter déclaratif de
Jenkins (`/pipeline-model-converter/validate`).
