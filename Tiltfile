# -*- mode: Python -*-
# Boucle de dev interne sur kind : `make kind-up && tilt up`.
# kind-up installe Envoy Gateway : la gateway est aussi joignable via http://localhost/api (HTTPRoute).
# Chaque modification d'un service reconstruit son image, la pousse dans le registre
# local et redéploie le chart Helm ; les tests unitaires du service sont relancés.

load('ext://namespace', 'namespace_create')

allow_k8s_contexts('kind-shopflow')
default_registry('localhost:5001')
update_settings(max_parallel_updates=4, k8s_upsert_timeout_secs=120)

NAMESPACE = 'shopflow-dev'
CHART = 'deploy/helm/microservice'

# Services à lancer : `tilt up -- --services catalog,gateway` pour un sous-ensemble.
config.define_string_list('services')
cfg = config.parse()
SERVICES = cfg.get('services', ['catalog', 'orders', 'inventory', 'analytics', 'gateway', 'web'])

# Tests unitaires déclenchés par les changements de fichiers.
UNIT_TESTS = {
    'catalog': 'cd services/catalog && go test -race ./...',
    'orders': 'cd services/orders && go test -race -short ./...',
    'gateway': 'cd services/gateway && go test -race ./...',
    'inventory': 'cd services/inventory && python -m pytest -q',
    'analytics': 'cd services/analytics && python -m pytest -q',
    'web': 'cd services/web && npm test',
}
# La console web est aussi servie par le Gateway sur http://localhost/ (HTTPRoute /).
PORTS = {'gateway': 8080, 'catalog': 8081, 'orders': 8082, 'inventory': 8083, 'analytics': 8084, 'web': 8085}

# Dépendances de données (PostgreSQL, NATS JetStream).
k8s_yaml('deploy/dev/data.yaml')
k8s_resource('postgres', labels=['data'])
k8s_resource('nats', labels=['data'])

namespace_create(NAMESPACE)
k8s_yaml(blob('''
apiVersion: v1
kind: Secret
metadata:
  name: orders-database
  namespace: %s
type: Opaque
stringData:
  url: postgres://orders:orders-local-only@postgres.shopflow-data.svc.cluster.local:5432/orders?sslmode=disable
''' % NAMESPACE))

for svc in SERVICES:
    src = 'services/%s' % svc
    image = 'shopflow-%s' % svc

    docker_build(
        image,
        src,
        build_args={'VERSION': 'tilt'},
        ignore=['**/*_test.go', 'tests', '**/__pycache__', '.venv', '.pytest_cache', '.mypy_cache',
                'node_modules', 'dist', 'coverage', '**/*.test.ts', '**/*.test.tsx'],
    )

    k8s_yaml(helm(
        CHART,
        name=svc,
        namespace=NAMESPACE,
        values=[
            'deploy/helm/values/%s/values.yaml' % svc,
            'deploy/helm/values/%s/values-dev.yaml' % svc,
        ],
        set=[
            'image.repository=%s' % image,
            'image.tag=tilt',
            # Pas de collector dans la boucle locale : SDK OpenTelemetry désactivé.
            'telemetry.enabled=false',
            'env.OTEL_SDK_DISABLED=true',
            # Secret orders-database créé ci-dessus : pas d'External Secrets Operator dans la boucle locale.
            'externalSecrets.enabled=false',
            # Ni KEDA ni Argo Rollouts dans la boucle locale : Deployment et réplica fixe.
            'keda.enabled=false',
            'rollout.enabled=false',
        ],
    ))

    deps = ['postgres', 'nats'] if svc in ('orders', 'inventory', 'analytics') else []
    if svc == 'gateway':
        deps = [s for s in SERVICES if s not in ('gateway', 'web')]
    k8s_resource(
        svc,
        port_forwards=['%d:8080' % PORTS[svc]],
        resource_deps=deps,
        labels=['services'],
    )

    local_resource(
        '%s-unit-tests' % svc,
        UNIT_TESTS[svc],
        deps=[src],
        ignore=['%s/**/__pycache__' % src, '%s/node_modules' % src, '%s/dist' % src, '%s/coverage' % src],
        allow_parallel=True,
        auto_init=False,
        labels=['tests'],
    )

local_resource(
    'smoke-test',
    'BASE_URL=http://localhost:8080 ./scripts/smoke-test.sh',
    resource_deps=SERVICES,
    trigger_mode=TRIGGER_MODE_MANUAL,
    auto_init=False,
    labels=['tests'],
)
