# Déploiement

## Cluster local (kind)

```bash
make kind-up     # cluster « shopflow » : 1 control-plane + 2 workers (zones a/b), ingress-nginx, registre localhost:5001
make kind-load   # build des 4 images et push vers localhost:5001/shopflow-<service>:dev
make kind-down
```

- [`kind/cluster.yaml`](kind/cluster.yaml) : topologie du cluster. Les workers portent un label de zone
  pour tester les règles de répartition (`topologySpreadConstraints`) du chart Helm.
- Les ports 80/443 du control-plane sont publiés sur l'hôte : l'ingress répond sur `http://localhost`.
- Le registre local est branché sur le réseau `kind` et déclaré dans `kube-public/local-registry-hosting`
  (KEP-1755), ce qui le rend détectable par Tilt et les autres outils.
- Le script est idempotent ; il est exécuté deux fois dans la CI (workflow `Kubernetes`).
