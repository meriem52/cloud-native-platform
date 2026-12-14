// Construit l'image d'un service et refuse une image qui s'exécute en root.
// Renvoie la référence de l'image construite.
//   def image = shopflowBuildImage(service: 'orders', tag: env.IMAGE_TAG)
def call(Map args = [:]) {
    String service = args.service
    String tag = args.tag
    if (!service || !(service ==~ /[a-z][a-z0-9-]*/)) {
        error("shopflowBuildImage: service invalide : '${service}'")
    }
    if (!tag || !(tag ==~ /[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}/)) {
        error("shopflowBuildImage: tag invalide : '${tag}'")
    }
    String repository = args.repository ?: "shopflow/${service}"
    String context = args.context ?: "services/${service}"
    String image = "${repository}:${tag}"

    withEnv(["SHOPFLOW_IMAGE=${image}", "SHOPFLOW_CONTEXT=${context}", "SHOPFLOW_VERSION=${tag}"]) {
        sh 'docker build --pull --build-arg VERSION="$SHOPFLOW_VERSION" -t "$SHOPFLOW_IMAGE" "$SHOPFLOW_CONTEXT"'
        String user = sh(script: 'docker inspect -f "{{.Config.User}}" "$SHOPFLOW_IMAGE"', returnStdout: true).trim()
        if (!user || user in ['root', '0', '0:0']) {
            error("Image ${image} must not run as root (user='${user}')")
        }
    }
    return image
}
