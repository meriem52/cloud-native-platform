// Pipeline Jenkins de ShopFlow (complément de GitHub Actions).
// Exécuté par le job multibranche défini dans ci/jenkins/casc/jenkins.yaml.
// Prérequis côté agent : Docker (plugin Docker Pipeline) ; chaque étape tourne dans
// une image d'outillage épinglée, rien n'est installé sur l'agent.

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
      parallel {
        stage('catalog') {
          when { anyOf { changeset 'services/catalog/**'; changeset 'Jenkinsfile'; branch 'main' } }
          agent { docker { image 'golang:1.26'; reuseNode true; args '-e HOME=/tmp -e GOCACHE=/tmp/go-cache -e GOPATH=/tmp/go' } }
          steps { dir('services/catalog') { goTest() } }
        }
        stage('orders') {
          when { anyOf { changeset 'services/orders/**'; changeset 'Jenkinsfile'; branch 'main' } }
          agent { docker { image 'golang:1.26'; reuseNode true; args '-e HOME=/tmp -e GOCACHE=/tmp/go-cache -e GOPATH=/tmp/go' } }
          steps { dir('services/orders') { goTest() } }
        }
        stage('gateway') {
          when { anyOf { changeset 'services/gateway/**'; changeset 'Jenkinsfile'; branch 'main' } }
          agent { docker { image 'golang:1.26'; reuseNode true; args '-e HOME=/tmp -e GOCACHE=/tmp/go-cache -e GOPATH=/tmp/go' } }
          steps { dir('services/gateway') { goTest() } }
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
      }
    }

    stage('Build images') {
      steps {
        script {
          def services = ['catalog', 'orders', 'gateway', 'inventory']
          parallel services.collectEntries { svc ->
            [(svc): {
              sh "docker build --pull --build-arg VERSION=${env.IMAGE_TAG} -t shopflow/${svc}:${env.IMAGE_TAG} services/${svc}"
              def user = sh(script: "docker inspect -f '{{.Config.User}}' shopflow/${svc}:${env.IMAGE_TAG}", returnStdout: true).trim()
              if (!user || user in ['root', '0', '0:0']) {
                error("Image shopflow/${svc} must not run as root (user='${user}')")
              }
            }]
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
  }

  post {
    always {
      junit allowEmptyResults: true, testResults: 'services/**/junit*.xml'
      cleanWs(deleteDirs: true, notFailBuild: true)
    }
    failure { echo "Build en échec : ${env.BUILD_URL}" }
  }
}

// Tests Go avec race detector et rapport JUnit (go-junit-report).
def goTest() {
  sh '''
    test -z "$(gofmt -l .)" || { gofmt -l .; exit 1; }
    go vet ./...
    go install github.com/jstemmer/go-junit-report/v2@v2.1.0
    status=0
    go test -race -coverprofile=coverage.out -v ./... > test.log 2>&1 || status=$?
    cat test.log
    "$GOPATH/bin/go-junit-report" -in test.log > junit.xml
    exit "$status"
  '''
}
