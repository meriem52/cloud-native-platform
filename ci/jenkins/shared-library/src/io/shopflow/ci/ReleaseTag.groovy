package io.shopflow.ci

/**
 * Tag de release produit par release-please : {@code <component>-v<MAJOR>.<MINOR>.<PATCH>}
 * (par exemple {@code orders-v1.4.0}). Les images publiées pour ce tag portent la version seule
 * ({@code ghcr.io/<owner>/shopflow-orders:1.4.0}).
 *
 * Code volontairement simple (pas d'exception, pas de Matcher conservé) : il s'exécute aussi
 * dans le bac à sable Groovy de Jenkins et doit rester sérialisable entre deux étapes.
 */
class ReleaseTag implements Serializable {

    private static final long serialVersionUID = 1L

    static final String COMPONENT_PATTERN = /[a-z][a-z0-9]*(-[a-z0-9]+)*/
    static final String SEMVER_PATTERN = /(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)/

    final String component
    final String version

    ReleaseTag(String component, String version) {
        this.component = component
        this.version = version
    }

    /** Analyse un nom de tag ; renvoie {@code null} s'il ne suit pas la convention. */
    static ReleaseTag parse(String tag) {
        if (tag == null) {
            return null
        }
        String name = tag.trim()
        int separator = name.lastIndexOf('-v')
        if (separator <= 0) {
            return null
        }
        String component = name.substring(0, separator)
        String version = name.substring(separator + 2)
        if (!(component ==~ COMPONENT_PATTERN) || !(version ==~ SEMVER_PATTERN)) {
            return null
        }
        return new ReleaseTag(component, version)
    }

    /** Vrai si le composant est un service déployable (et non « platform », par exemple). */
    boolean isServiceOf(Collection<String> services) {
        return services != null && services.contains(component)
    }

    /** Tag d'image publié par la CI pour cette release. */
    String getImageTag() {
        return version
    }

    @Override
    String toString() {
        return component + '-v' + version
    }
}
