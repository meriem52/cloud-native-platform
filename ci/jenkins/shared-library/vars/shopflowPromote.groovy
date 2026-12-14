import io.shopflow.ci.PromotionRequest

// Promotion GitOps par pull request : met à jour deploy/helm/values/<service>/values-<env>.yaml
// sur une branche dédiée et ouvre la PR vers main (jamais de push sur main). Nécessite git,
// curl et python3 sur l'agent. Renvoie [changed: bool, branch: String, pullRequest: String].
//
//   shopflowPromote(environment: 'prod', tag: '1.4.0', services: ['orders'],
//                   credentialsId: 'github-promotion', imageRegistry: 'https://ghcr.io')
//
// Paramètres : environment, tag, services (obligatoires) ; repository (owner/repo),
// remote (URL Git, défaut : GitHub du dépôt), baseBranch (main), credentialsId (identifiants
// « username/password » dont le mot de passe est un jeton GitHub), openPullRequest (true),
// imageRegistry + imageNamePrefix (attente des images publiées), imageWaitSeconds (600).
def call(Map args = [:]) {
    List<String> services = []
    for (Object service : (args.services ?: [])) {
        services.add(service.toString())
    }
    PromotionRequest request = new PromotionRequest(args.environment as String, args.tag as String, services)
    String problem = request.validationError()
    if (problem) {
        error("shopflowPromote: ${problem}")
    }

    String repository = args.repository ?: 'meriem52/cloud-native-platform'
    String owner = repository.tokenize('/')[0]
    String remote = args.remote ?: "https://github.com/${repository}.git"
    boolean openPullRequest = args.containsKey('openPullRequest') ? args.openPullRequest as boolean : true
    String workDir = "${env.WORKSPACE_TMP ?: pwd(tmp: true)}/shopflow-promote"
    String resultFile = "${workDir}.result"
    String script = "${workDir}.sh"

    List<String> variables = [
        "PROMOTE_ENV=${request.environment}",
        "PROMOTE_TAG=${request.tag}",
        "PROMOTE_SERVICES=${request.services.join(' ')}",
        "PROMOTE_BRANCH=${request.branch}",
        "PROMOTE_TITLE=${request.title}",
        "GIT_REMOTE=${remote}",
        "BASE_BRANCH=${args.baseBranch ?: 'main'}",
        "OPEN_PR=${openPullRequest}",
        "GITHUB_API=${args.githubApi ?: 'https://api.github.com'}",
        "GITHUB_REPOSITORY=${repository}",
        "WORK_DIR=${workDir}",
        "RESULT_FILE=${resultFile}",
        "IMAGE_WAIT_SECONDS=${args.imageWaitSeconds ?: 600}",
    ]
    if (args.imageRegistry) {
        variables.add("IMAGE_REGISTRY=${args.imageRegistry}")
        variables.add("IMAGE_NAME_PREFIX=${args.imageNamePrefix ?: owner + '/shopflow-'}")
    }

    writeFile file: script, text: libraryResource('io/shopflow/ci/promote.sh')
    withEnv(variables) {
        if (args.credentialsId) {
            withCredentials([usernamePassword(credentialsId: args.credentialsId,
                                              usernameVariable: 'GIT_USERNAME', passwordVariable: 'GIT_PASSWORD')]) {
                sh "bash '${script}'"
            }
        } else {
            sh "bash '${script}'"
        }
    }

    Map<String, String> result = [:]
    for (String line : readFile(resultFile).split('\n')) {
        int separator = line.indexOf('=')
        if (separator > 0) {
            result[line.substring(0, separator)] = line.substring(separator + 1)
        }
    }
    Map outcome = [changed: result.changed == 'true', branch: result.branch ?: '', pullRequest: result.pull_request ?: '']
    echo(outcome.changed ? "Promotion ${request.title} : ${outcome.pullRequest ?: outcome.branch}" : "Déjà promu : ${request.title}")
    return outcome
}
