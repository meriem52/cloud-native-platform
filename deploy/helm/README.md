# Chart Helm `microservice`

Un seul chart générique déploie les quatre services ; chaque service n'a que ses valeurs propres.

```text
deploy/helm/
├── microservice/            # chart : Deployment, Service, ServiceAccount, HPA, PDB, HTTPRoute, NetworkPolicy
│   ├── values.schema.json   # contrat des valeurs (refuse par exemple un pod root)
│   └── tests/               # tests helm-unittest (24 cas)
└── values/<service>/
    ├── values.yaml          # image, variables, secrets, NetworkPolicy du service
    ├── values-dev.yaml      # 1 réplica, logs debug
    ├── values-prod.yaml     # 3 à 12 réplicas (HPA), PDB
    └── values-<cluster>.yaml # cluster distant (optionnel), ex. aws-dev : route HTTPS et nom public
```

## Choix par défaut (production-ready)

- **Sécurité** : `runAsNonRoot`, seccomp `RuntimeDefault`, système de fichiers en lecture seule, aucune
  capability, pas d'escalade de privilèges, pas de token de ServiceAccount monté. Le schéma JSON refuse
  un pod root.
- **Disponibilité** : rolling update sans perte de capacité (`maxUnavailable: 0`), PDB, répartition des
  réplicas par zone et par nœud (`topologySpreadConstraints`), `preStop` de 5 s pour laisser les
  endpoints se retirer avant `SIGTERM`, probes startup / liveness / readiness.
- **Ressources** : requests CPU/mémoire/stockage éphémère, limites mémoire et stockage. Pas de limite
  CPU, pour éviter le throttling CFS (choix documenté dans `scripts/helm-validate.sh`).
- **Réseau** : NetworkPolicy par service, deny implicite, DNS autorisé ; seule la gateway reçoit le
  trafic des proxys Envoy du `Gateway` `shopflow`, les services n'acceptent que la gateway.
- **Images immuables** : tag par défaut = `appVersion`, `image.digest` prioritaire s'il est fourni.

## Exposition (Gateway API)

Le service s'expose par une `HTTPRoute` attachée au `Gateway` partagé `shopflow`
([ADR 0007](../../docs/adr/0007-gateway-api-avec-envoy-gateway.md)) ; adresse et TLS relèvent du Gateway.

```yaml
httpRoute:
  enabled: true
  path: /api                  # PathPrefix par défaut
  hostnames: [shopflow.example.com]   # vide : tous les noms acceptés par le listener
  timeouts: {request: 30s}
```

L'ancienne clé `ingress` est refusée par `values.schema.json`.

## Validation

```bash
./scripts/helm-validate.sh
```

`helm lint --strict`, `helm unittest`, rendu de chaque service en dev, prod et par cluster distant (`deploy/argocd/clusters`), `kubeconform -strict`
(schémas Kubernetes 1.33) et `kube-score`. Exécuté par le workflow `Helm` à chaque PR.

## Déploiement manuel

```bash
helm upgrade --install orders deploy/helm/microservice -n shopflow --create-namespace \
  -f deploy/helm/values/orders/values.yaml -f deploy/helm/values/orders/values-dev.yaml
```

En cible, le déploiement est fait par Argo CD (phase P5).
