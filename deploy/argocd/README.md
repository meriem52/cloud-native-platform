# GitOps avec Argo CD

```text
deploy/argocd/
├── install/values.yaml     # valeurs du chart argo-cd (OCI ghcr.io/argoproj/argo-helm)
├── root.yaml               # Application racine (app-of-apps)
└── apps/
    ├── 00-project.yaml     # AppProject shopflow : dépôt, namespaces et ressources autorisés
    └── 10-services.yaml    # ApplicationSet : une Application par environnement × service
```

## Démarrage

```bash
make kind-up                  # cluster local avec ingress-nginx
./scripts/argocd-up.sh        # Argo CD + Application racine
```

## Principes

- **App-of-apps** : seule `root.yaml` est appliquée à la main ; tout le reste vient de Git.
- **ApplicationSet matrix** : environnements (`dev`, `prod`) × dossiers `deploy/helm/values/*`.
  Ajouter un service = ajouter son dossier de valeurs.
- **Politique par environnement** : `dev` en synchro automatique (prune, self-heal) ; `prod` en
  synchro manuelle, bloquée le week-end par une *sync window*.
- **Sync waves** : AppProject (-10), services métier (0), `orders` (1), `gateway` (2). La santé
  des Applications enfant est déclarée dans `argocd-cm` pour que les vagues s'attendent.
- **Hook PostSync** : en `dev`, un Job de smoke test interroge la sonde de readiness du service ;
  une synchro n'est réussie que si le service répond. Le pod du hook a sa propre NetworkPolicy.

## Vérification en CI (`.github/workflows/argocd.yml`)

kubeconform avec les schémas des CRD Argo CD, puis installation réelle sur kind : l'Application
racine doit être `Synced`/`Healthy` et l'ApplicationSet doit générer le bon nombre d'Applications
avec les politiques attendues (auto-sync, waves, namespace, hook).
