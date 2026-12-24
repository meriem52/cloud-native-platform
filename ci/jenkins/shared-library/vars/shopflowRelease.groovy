import io.shopflow.ci.ReleaseTag

// Décrit le tag de release en cours de build (release-please : <service>-vX.Y.Z).
// Renvoie [service:, version:, imageTag:] ou null si le build ne porte pas un tag de service.
//   def release = shopflowRelease(services: ['catalog', 'orders'])
def call(Map args = [:]) {
    String name = args.tag ?: env.TAG_NAME
    ReleaseTag tag = ReleaseTag.parse(name)
    List<String> services = args.services ?: ['analytics', 'catalog', 'gateway', 'inventory', 'orders', 'web']
    if (tag == null || !tag.isServiceOf(services)) {
        echo("Tag '${name}' : pas une release de service, aucune promotion.")
        return null
    }
    return [service: tag.component, version: tag.version, imageTag: tag.imageTag]
}
