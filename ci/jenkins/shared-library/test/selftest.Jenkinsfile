// Test d'intégration de la bibliothèque partagée sur un vrai contrôleur Jenkins (job
// « shopflow-library-selftest » créé par JCasC, lancé par le workflow GitHub Actions « Jenkins »).
// La bibliothèque est chargée depuis la même révision que ce fichier, donc dans le bac à sable :
// le test échoue aussi si une étape utilise une méthode non autorisée par script-security.

library(identifier: 'shopflow@selftest', retriever: legacySCM(scm: scm, libraryPath: 'ci/jenkins/shared-library/'))

pipeline {
  agent any

  options {
    timeout(time: 20, unit: 'MINUTES')
    timestamps()
    buildDiscarder(logRotator(numToKeepStr: '5'))
  }

  stages {
    stage('Release tags') {
      steps {
        script {
          def release = shopflowRelease(tag: 'orders-v1.4.0')
          if (release != [service: 'orders', version: '1.4.0', imageTag: '1.4.0']) {
            error("shopflowRelease: résultat inattendu ${release}")
          }
          for (String ignored : ['platform-v1.0.0', 'orders-v1.4', 'main']) {
            if (shopflowRelease(tag: ignored) != null) {
              error("shopflowRelease: '${ignored}' ne doit pas déclencher de promotion")
            }
          }
        }
      }
    }

    stage('Promotion (dépôt Git local)') {
      steps {
        sh '''
          set -eu
          seed="${WORKSPACE_TMP}/seed"
          rm -rf "$seed" "${WORKSPACE_TMP}/remote.git"
          mkdir -p "$seed/deploy/helm" "$seed/tools"
          cp -r deploy/helm/values "$seed/deploy/helm/"
          cp -r tools/promote "$seed/tools/"
          git -C "$seed" init --quiet -b main
          git -C "$seed" -c user.name=selftest -c user.email=selftest@example.com add -A
          git -C "$seed" -c user.name=selftest -c user.email=selftest@example.com commit --quiet -m seed
          git clone --quiet --bare "$seed" "${WORKSPACE_TMP}/remote.git"
        '''
        script {
          def promotion = shopflowPromote(environment: 'prod', tag: '1.4.0', services: ['orders', 'catalog'],
                                          remote: "file://${env.WORKSPACE_TMP}/remote.git", openPullRequest: false)
          if (!promotion.changed || promotion.branch != 'promote/prod-catalog-orders-1.4.0' || promotion.pullRequest) {
            error("shopflowPromote: résultat inattendu ${promotion}")
          }
          def again = shopflowPromote(environment: 'prod', tag: '1.4.0', services: ['catalog', 'orders'],
                                      remote: "file://${env.WORKSPACE_TMP}/remote.git", openPullRequest: false)
          if (again.branch != promotion.branch) {
            error('shopflowPromote: une relance doit réutiliser la même branche')
          }
        }
        sh '''
          set -eu
          for svc in catalog orders; do
            git -C "${WORKSPACE_TMP}/remote.git" show "promote/prod-catalog-orders-1.4.0:deploy/helm/values/${svc}/values-prod.yaml" \
              | grep -q 'tag: 1.4.0'
          done
          test "$(git -C "${WORKSPACE_TMP}/remote.git" rev-list --count main)" = 1
        '''
        script {
          boolean refused = false
          try {
            shopflowPromote(environment: 'prod', tag: 'latest', services: ['orders'], openPullRequest: false)
          } catch (err) {
            refused = true
            echo "Refus attendu : ${err.message}"
          }
          if (!refused) {
            error('shopflowPromote: un tag mutable doit être refusé')
          }
        }
      }
    }

    stage('Build & scan') {
      steps {
        script {
          def image = shopflowBuildImage(service: 'gateway', tag: "selftest-${env.BUILD_NUMBER}")
          def report = shopflowScanImage(image: image, failOnFindings: false)
          def scan = readFile(report)
          if (!scan.contains('"ArtifactName"')) {
            error("shopflowScanImage: rapport Trivy invalide (${report})")
          }
          sh "docker image rm '${image}'"
        }
      }
    }
  }
}
