// Analyse de vulnérabilités d'une image locale avec Trivy (image épinglée, base de données en
// cache dans un volume Docker). Échoue sur les vulnérabilités corrigeables de sévérité donnée,
// archive le rapport JSON et renvoie son chemin.
//   shopflowScanImage(image: 'shopflow/orders:abc123')
//   shopflowScanImage(image: img, severity: 'CRITICAL', failOnFindings: false)
def call(Map args = [:]) {
    String image = args.image
    if (!image || !(image ==~ /[a-z0-9][a-z0-9._\/-]*(:[A-Za-z0-9_][A-Za-z0-9_.-]*)?/)) {
        error("shopflowScanImage: image invalide : '${image}'")
    }
    String severity = args.severity ?: 'HIGH,CRITICAL'
    if (!(severity ==~ /(UNKNOWN|LOW|MEDIUM|HIGH|CRITICAL)(,(UNKNOWN|LOW|MEDIUM|HIGH|CRITICAL))*/)) {
        error("shopflowScanImage: sévérité invalide : '${severity}'")
    }
    boolean failOnFindings = args.containsKey('failOnFindings') ? args.failOnFindings as boolean : true
    String trivyImage = args.trivyImage ?: 'aquasec/trivy:0.77.0'
    String report = args.report ?: "trivy-${image.replaceAll('[^A-Za-z0-9_.-]', '_')}.json"

    withEnv([
        "SHOPFLOW_IMAGE=${image}",
        "TRIVY_IMAGE=${trivyImage}",
        "TRIVY_SEVERITY=${severity}",
        "TRIVY_EXIT_CODE=${failOnFindings ? 1 : 0}",
        "TRIVY_REPORT=${report}"
    ]) {
        // Le socket Docker est monté pour analyser l'image locale sans la pousser.
        sh '''
            set -eu
            trivy() {
              docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v shopflow-trivy-cache:/root/.cache \
                "$TRIVY_IMAGE" image --quiet --scanners vuln --ignore-unfixed "$@" "$SHOPFLOW_IMAGE"
            }
            trivy --format json --severity "$TRIVY_SEVERITY" > "$TRIVY_REPORT"
            trivy --format table --severity "$TRIVY_SEVERITY" --exit-code "$TRIVY_EXIT_CODE"
        '''
    }
    archiveArtifacts artifacts: report, allowEmptyArchive: false
    return report
}
