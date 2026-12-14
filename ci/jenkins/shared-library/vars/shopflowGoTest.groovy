// Tests d'un service Go dans le répertoire courant : gofmt, go vet, tests avec race detector,
// couverture et rapport JUnit (go-junit-report). À appeler dans un agent disposant de Go.
//   dir('services/orders') { shopflowGoTest() }
def call(Map args = [:]) {
    String junitReportVersion = args.junitReportVersion ?: 'v2.1.0'
    withEnv(["GO_JUNIT_REPORT_VERSION=${junitReportVersion}"]) {
        sh '''
            set -eu
            test -z "$(gofmt -l .)" || { gofmt -l .; exit 1; }
            go vet ./...
            go install "github.com/jstemmer/go-junit-report/v2@${GO_JUNIT_REPORT_VERSION}"
            status=0
            go test -race -coverprofile=coverage.out -v ./... > test.log 2>&1 || status=$?
            cat test.log
            "$(go env GOPATH)/bin/go-junit-report" -in test.log > junit.xml
            exit "$status"
        '''
    }
}
