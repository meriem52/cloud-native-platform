# Déploiement

## Cluster local (kind)

```bash
make kind-up     # cluster « shopflow » : 1 control-plane + 2 workers (zones a/b), Envoy Gateway, registre localhost:5001
make kind-load   # build des 4 images et push vers localhost:5001/shopflow-<service>:dev
make kind-down
```

- Add-ons plateforme (cert-manager, external-dns, metrics-server) : voir [`platform/`](platform/README.md).
- [`kind/cluster.yaml`](kind/cluster.yaml) : topologie du cluster. Les workers portent un label de zone
  pour tester les règles de répartition (`topologySpreadConstraints`) du chart Helm.
- Point d'entrée Gateway API ([ADR 0007](../docs/adr/0007-gateway-api-avec-envoy-gateway.md)) :
  `scripts/gateway-up.sh` installe Envoy Gateway et le `Gateway` partagé `shopflow` depuis la
  définition GitOps de l'add-on [`envoy-gateway`](platform/addons/envoy-gateway). Le port 80 de l'hôte
  est publié vers le NodePort 30080 du proxy : la gateway répond sur `http://localhost/api`.
  Un cluster créé avant cette migration doit être recréé (`make kind-down kind-up`).
- Le registre local est branché sur le réseau `kind` et déclaré dans `kube-public/local-registry-hosting`
  (KEP-1755), ce qui le rend détectable par Tilt et les autres outils.
- Le script est idempotent ; il est exécuté deux fois dans la CI (workflow `Kubernetes`).

## Boucle de dev interne (Tilt)

```bash
make kind-up
make dev                                  # tilt up : UI sur http://localhost:10350
tilt up -- --services catalog,gateway     # sous-ensemble de services
```

Le [`Tiltfile`](../Tiltfile) construit chaque service, pousse l'image dans le registre local et
déploie le chart Helm avec les valeurs `dev` dans `shopflow-dev`. PostgreSQL et NATS JetStream
viennent de [`dev/data.yaml`](dev/data.yaml). Les tests unitaires de chaque service sont des
ressources Tilt relancées à la modification ; le smoke test de bout en bout se déclenche depuis l'UI.
Port-forwards : gateway 8080, catalog 8081, orders 8082, inventory 8083. La gateway est aussi
exposée par son `HTTPRoute` sur `http://localhost/api`.

En CI, le workflow `Tilt` lance `tilt ci` sur kind puis le smoke test via le gateway.
