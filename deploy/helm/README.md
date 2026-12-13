# Chart Helm `microservice`

Un seul chart générique déploie les quatre services ; chaque service n'a que ses valeurs propres.

```text
deploy/helm/
├── microservice/            # chart : Deployment, Service, ServiceAccount, HPA, PDB, Ingress, NetworkPolicy
│   ├── values.schema.json   # contrat des valeurs (refuse par exemple un pod root)
│   └── tests/               # tests helm-unittest (15 cas)
└── values/<service>/
    ├── values.yaml          # image, variables, secrets, NetworkPolicy du service
    ├── values-dev.yaml      # 1 réplica, logs debug
    └── values-prod.yaml     # 3 à 12 réplicas (HPA), PDB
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
  trafic de l'ingress, les services n'acceptent que la gateway.
- **Images immuables** : tag par défaut = `appVersion`, `image.digest` prioritaire s'il est fourni.

## Validation

```bash
./scripts/helm-validate.sh
```

`helm lint --strict`, `helm unittest`, rendu de chaque service en dev et prod, `kubeconform -strict`
(schémas Kubernetes 1.33) et `kube-score`. Exécuté par le workflow `Helm` à chaque PR.

## Déploiement manuel

```bash
helm upgrade --install orders deploy/helm/microservice -n shopflow --create-namespace \
  -f deploy/helm/values/orders/values.yaml -f deploy/helm/values/orders/values-dev.yaml
```

En cible, le déploiement est fait par Argo CD (phase P5).
