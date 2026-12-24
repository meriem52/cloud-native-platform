// Pipeline Jenkins de ShopFlow (complément de GitHub Actions).
// Exécuté par le job multibranche défini dans ci/jenkins/casc/jenkins.yaml.
// Prérequis côté agent : Docker (plugin Docker Pipeline) ; chaque étape tourne dans
// une image d'outillage épinglée, rien n'est installé sur l'agent.
//
// Étapes réutilisables (tests Go, build, scan, promotion) : bibliothèque partagée
// ci/jenkins/shared-library, chargée depuis la même révision que ce Jenkinsfile. Une branche qui
// modifie la bibliothèque est donc construite avec sa propre version, exécutée dans le bac à sable.
// Un tag de release (<service>-vX.Y.Z, release-please) ne rejoue pas la CI : il déclenche
// uniquement la promotion GitOps de l'image publiée vers prod, par pull request.

library(identifier: 'shopflow@current', retriever: legacySCM(scm: scm, libraryPath: 'ci/jenkins/shared-library/'))

pipeline {
  agent any

  options {
    timeout(time: 45, unit: 'MINUTES')
    timestamps()
    disableConcurrentBuilds(abortPrevious: true)
    buildDiscarder(logRotator(numToKeepStr: '30', artifactNumToKeepStr: '10'))
    skipDefaultCheckout(false)
  }

  environment {
    IMAGE_TAG = "${env.GIT_COMMIT?.take(12) ?: 'local'}"
    GOFLAGS = '-buildvcs=false'
  }

  stages {
    stage('Lint') {
      when { not { buildingTag() } }
      agent {
        docker {
          image 'python:3.12-slim'
          args '-u root'
          reuseNode true
        }
      }
      steps {
        sh '''
          apt-get update -qq && apt-get install -y -qq --no-install-recommends git >/dev/null
          git config --global --add safe.directory "$WORKSPACE"
          pip install -q pre-commit
          SKIP=gitleaks pre-commit run --all-files --show-diff-on-failure
        '''
      }
    }

    stage('Tests') {
      when { not { buildingTag() } }
      parallel {
        stage('catalog') {
          when { anyOf { changeset 'services/catalog/**'; changeset 'Jenkinsfile'; branch 'main' } }
          agent { docker { image 'golang:1.26'; reuseNode true; args '-e HOME=/tmp -e GOCACHE=/tmp/go-cache -e GOPATH=/tmp/go' } }
          steps { dir('services/catalog') { shopflowGoTest() } }
        }
        stage('orders') {
          when { anyOf { changeset 'services/orders/**'; changeset 'Jenkinsfile'; branch 'main' } }
          agent { docker { image 'golang:1.26'; reuseNode true; args '-e HOME=/tmp -e GOCACHE=/tmp/go-cache -e GOPATH=/tmp/go' } }
          steps { dir('services/orders') { shopflowGoTest() } }
        }
        stage('gateway') {
          when { anyOf { changeset 'services/gateway/**'; changeset 'Jenkinsfile'; branch 'main' } }
          agent { docker { image 'golang:1.26'; reuseNode true; args '-e HOME=/tmp -e GOCACHE=/tmp/go-cache -e GOPATH=/tmp/go' } }
          steps { dir('services/gateway') { shopflowGoTest() } }
        }
        stage('inventory') {
          when { anyOf { changeset 'services/inventory/**'; changeset 'Jenkinsfile'; branch 'main' } }
          agent { docker { image 'python:3.12-slim'; reuseNode true; args '-e HOME=/tmp' } }
          steps {
            dir('services/inventory') {
              sh '''
                python -m venv /tmp/venv && . /tmp/venv/bin/activate
                pip install -q -e ".[dev]"
                ruff check . && ruff format --check . && mypy src
                pytest --cov=inventory --cov-report=xml:coverage.xml --junitxml=junit.xml --cov-fail-under=85 -m "not integration"
              '''
            }
          }
          post { always { junit allowEmptyResults: true, testResults: 'services/inventory/junit.xml' } }
        }
        stage('analytics') {
          when { anyOf { changeset 'services/analytics/**'; changeset 'Jenkinsfile'; branch 'main' } }
          agent { docker { image 'python:3.12-slim'; reuseNode true; args '-e HOME=/tmp' } }
          steps {
            dir('services/analytics') {
              sh '''
                python -m venv /tmp/venv-analytics && . /tmp/venv-analytics/bin/activate
                pip install -q -e ".[dev]"
                ruff check . && ruff format --check . && mypy src
                pytest --cov=analytics --cov-report=xml:coverage.xml --junitxml=junit.xml --cov-fail-under=85 -m "not integration"
              '''
            }
          }
          post { always { junit allowEmptyResults: true, testResults: 'services/analytics/junit.xml' } }
        }
        stage('web') {
          when { anyOf { changeset 'services/web/**'; changeset 'Jenkinsfile'; branch 'main' } }
          agent { docker { image 'node:22-alpine'; reuseNode true; args '-e HOME=/tmp -e npm_config_cache=/tmp/npm-cache' } }
          steps {
            dir('services/web') {
              sh '''
                npm ci --no-audit --no-fund
                npm run lint && npm run typecheck
                npm run test:coverage -- --reporter=default --reporter=junit --outputFile.junit=junit.xml
                npm run build
              '''
            }
          }
          post { always { junit allowEmptyResults: true, testResults: 'services/web/junit.xml' } }
        }
      }
    }

    stage('Build & scan images') {
      when { not { buildingTag() } }
      steps {
        script {
          def services = ['catalog', 'orders', 'gateway', 'inventory', 'analytics', 'web']
          def images = [:]
          parallel services.collectEntries { svc ->
            [(svc): { images[svc] = shopflowBuildImage(service: svc, tag: env.IMAGE_TAG) }]
          }
          // Scans séquentiels (cache Trivy partagé) : bloquants sur les vulnérabilités critiques
          // corrigeables, rapports JSON archivés.
          for (String svc : services) {
            shopflowScanImage(image: images[svc], severity: 'CRITICAL')
          }
        }
      }
    }

    stage('End-to-end smoke test') {
      when { anyOf { branch 'main'; changeRequest() } }
      environment {
        TAG = "${env.IMAGE_TAG}"
        // Le contrôleur tourne lui-même dans un conteneur : la gateway est publiée sur
        // un port dédié de l'hôte Docker, joint via host.docker.internal.
        GATEWAY_PORT = '18080'
        COMPOSE_PROJECT_NAME = "shopflow-${env.BUILD_TAG}".toLowerCase().replaceAll('[^a-z0-9_-]', '-')
      }
      steps {
        sh 'docker compose up --no-build --wait --wait-timeout 180'
        sh 'BASE_URL=http://host.docker.internal:${GATEWAY_PORT} ./scripts/smoke-test.sh'
      }
      post {
        failure { sh 'docker compose logs --no-color > compose.log || true'; archiveArtifacts artifacts: 'compose.log', allowEmptyArchive: true }
        always { sh 'docker compose down -v || true' }
      }
    }

    stage('Release promotion') {
      when { buildingTag() }
      steps {
        script {
          def release = shopflowRelease()
          if (release) {
            // Attend l'image publiée par le workflow « Container images », puis ouvre la PR
            // qui pointe prod sur cette version (revue obligatoire, Argo CD synchronise après merge).
            def promotion = shopflowPromote(
              environment: 'prod',
              tag: release.imageTag,
              services: [release.service],
              credentialsId: 'github-promotion',
              imageRegistry: 'https://ghcr.io'
            )
            currentBuild.description = promotion.pullRequest ?: "prod utilise déjà ${release.imageTag}"
          }
        }
      }
    }
  }

  post {
    always {
      junit allowEmptyResults: true, testResults: 'services/**/junit*.xml'
      cleanWs(deleteDirs: true, notFailBuild: true)
    }
    failure { echo "Build en échec : ${env.BUILD_URL}" }
  }
}
