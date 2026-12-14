package io.shopflow.ci

/**
 * Demande de promotion GitOps : pointer un environnement sur un tag d'image immuable pour une
 * liste de services. Calcule le nom de branche et le titre de la pull request de promotion,
 * de façon déterministe pour qu'une relance réutilise la même branche et la même PR.
 */
class PromotionRequest implements Serializable {

    private static final long serialVersionUID = 1L

    /** Mêmes règles que tools/promote/promote.py : jamais de tag mutable (latest, main…). */
    static final String IMMUTABLE_TAG_PATTERN = /sha-[0-9a-f]{40}|(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)/
    static final String NAME_PATTERN = /[a-z][a-z0-9-]*/

    final String environment
    final String tag
    final List<String> services

    PromotionRequest(String environment, String tag, List<String> services) {
        this.environment = environment
        this.tag = tag
        List<String> sorted = []
        for (String service : (services ?: [])) {
            if (!sorted.contains(service)) {
                sorted.add(service)
            }
        }
        this.services = sorted.sort()
    }

    /** Message d'erreur si la demande est invalide, {@code null} sinon. */
    String validationError() {
        if (!environment || !(environment ==~ NAME_PATTERN)) {
            return "environnement invalide : '${environment}'".toString()
        }
        if (!tag || !(tag ==~ IMMUTABLE_TAG_PATTERN)) {
            return "tag refusé (attendu sha-<40 hex> ou X.Y.Z) : '${tag}'".toString()
        }
        if (services.isEmpty()) {
            return 'aucun service à promouvoir'
        }
        for (String service : services) {
            if (!(service ==~ NAME_PATTERN)) {
                return "nom de service invalide : '${service}'".toString()
            }
        }
        return null
    }

    String getBranch() {
        String shortTag = tag.startsWith('sha-') ? tag.substring(0, 16) : tag
        return 'promote/' + environment + '-' + services.join('-') + '-' + shortTag
    }

    String getTitle() {
        return 'chore(release): promote ' + services.join(', ') + ' ' + tag + ' to ' + environment
    }
}
