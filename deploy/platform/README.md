# Add-ons plateforme (GitOps)

Briques de cluster partagées par les services, déployées par Argo CD depuis ce dépôt
([ADR 0006](../../docs/adr/0006-add-ons-plateforme-en-gitops.md)).

| Add-on | Rôle | Namespace | Profil `local` (kind) |
| --- | --- | --- | --- |
| [cert-manager](addons/cert-manager) | Émission et renouvellement des certificats TLS | `cert-manager` | AC interne `shopflow-local-ca` |
| [external-dns](addons/external-dns) | Enregistrements DNS depuis les Services, Ingress et HTTPRoute | `external-dns` | fournisseur `inmemory`, zone `shopflow.local` |
| [metrics-server](addons/metrics-server) | API `metrics.k8s.io` (HPA, `kubectl top`) | `kube-system` | `--kubelet-insecure-tls` |
| [envoy-gateway](addons/envoy-gateway) | Contrôleur Gateway API (CRD comprises) et `Gateway` partagé | `envoy-gateway-system` | `Gateway` `shopflow`, HTTP en NodePort 30080 |

## Organisation

```text
deploy/platform/addons/<add-on>/
├── addon.yaml            # nom, namespace, chart (dépôt, nom, version épinglée), manifests: true|false
├── values.yaml           # valeurs communes à tous les clusters
├── values-<profil>.yaml  # surcharge propre au profil (optionnelle)
└── manifests/<profil>/   # ressources complémentaires (optionnelles), ex. ClusterIssuer
```

L'ApplicationSet `platform-addons` ([`05-platform.yaml`](../argocd/apps/05-platform.yaml)) croise la
liste des clusters avec les fichiers `addon.yaml` et génère une Application `<add-on>-<cluster>` à
trois sources : le chart upstream, les valeurs de ce dépôt et, si `manifests: true`, le dossier
`manifests/<profil>`. Synchro automatique avec prune et self-heal ; les CRD de cert-manager sont
conservées si l'Application est supprimée.

## Opérations courantes

- **Mettre à jour un add-on** : changer `chart.version` dans son `addon.yaml`, relire le changelog
  upstream, laisser la CI installer la nouvelle version sur kind.
- **Ajouter un add-on** : créer son dossier, ajouter son dépôt de charts et, s'il crée de nouveaux
  types de ressources cluster, les autoriser dans l'AppProject `platform`. Un chart OCI se déclare
  sans préfixe `oci://` et son registre s'ajoute dans `configs.repositories` des valeurs d'Argo CD
  (exemple : `docker.io/envoyproxy` pour envoy-gateway).
- **Ajouter un cluster** : l'enregistrer dans Argo CD (`argocd cluster add`), puis ajouter un élément
  `{cluster, server, profile}` à la liste de l'ApplicationSet.

## Utiliser les add-ons depuis un service

```yaml
# Certificat signé par l'AC locale
apiVersion: cert-manager.io/v1
kind: Certificate
spec:
  secretName: catalog-tls
  dnsNames: [catalog.shopflow.local]
  issuerRef: {group: cert-manager.io, kind: ClusterIssuer, name: shopflow-local-ca}
```

Exposer un service : une `HTTPRoute` attachée au `Gateway` `shopflow` (le chart `microservice` la
génère avec `httpRoute.enabled: true`). Seuls les namespaces `shopflow`, `shopflow-dev`,
`shopflow-staging` et `shopflow-prod` peuvent s'y attacher
([ADR 0007](../../docs/adr/0007-gateway-api-avec-envoy-gateway.md)).

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
spec:
  parentRefs: [{name: shopflow, namespace: envoy-gateway-system, sectionName: http}]
  hostnames: [catalog.shopflow.local]
  rules:
    - backendRefs: [{name: catalog, port: 80}]
```

Sur kind, Envoy Gateway est aussi installé hors Argo CD par `scripts/gateway-up.sh` (appelé par
`make kind-up`), avec le même chart, la même version et les mêmes valeurs que l'Application.

Une `HTTPRoute`, un Ingress ou un Service annoté `external-dns.kubernetes.io/hostname` sous `shopflow.local`
est publié par external-dns (préfixe d'annotation `external-dns.kubernetes.io/` depuis external-dns
v0.22 ; l'ancien préfixe `external-dns.alpha.kubernetes.io/` est ignoré par défaut) ;
en local, les enregistrements calculés apparaissent dans ses logs :

```bash
kubectl -n external-dns logs deploy/external-dns | grep shopflow.local
kubectl top pods -n shopflow-dev     # metrics-server
```

## Vérification en CI

Le job `platform add-ons on kind` du workflow `Argo CD` installe Argo CD, applique l'ApplicationSet
épinglé sur la révision de la PR, attend que chaque Application soit `Synced`/`Healthy`, puis teste :
`kubectl top nodes`, émission d'un certificat par `shopflow-local-ca`, calcul de l'enregistrement
d'un Ingress par external-dns, puis une requête de bout en bout NodePort → Envoy → `HTTPRoute` →
backend (un hôte non routé reçoit 404) et la publication DNS du nom de la route. Le job `validate`
vérifie que chaque `addon.yaml` épingle une version.

## Limites connues

- Profil `aws` (Route53, Let's Encrypt, Pod Identity, listener HTTPS du `Gateway`, service
  `LoadBalancer`) à venir (J30c). En local, le `Gateway` n'a qu'un listener HTTP.
