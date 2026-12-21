# Add-ons plateforme (GitOps)

Briques de cluster partagées par les services, déployées par Argo CD depuis ce dépôt
([ADR 0006](../../docs/adr/0006-add-ons-plateforme-en-gitops.md),
[ADR 0008](../../docs/adr/0008-dns-et-certificats-sur-aws.md) et
[ADR 0009](../../docs/adr/0009-exposition-https-sur-eks.md) pour AWS).

| Add-on | Rôle | Namespace | Profil `local` (kind) | Profil `aws` (EKS) |
| --- | --- | --- | --- | --- |
| [cert-manager](addons/cert-manager) | Émission et renouvellement des certificats TLS | `cert-manager` | AC interne `shopflow-local-ca` | Let's Encrypt `letsencrypt-staging` / `letsencrypt-prod`, DNS-01 Route53 |
| [external-dns](addons/external-dns) | Enregistrements DNS depuis les Services, Ingress et HTTPRoute | `external-dns` | fournisseur `inmemory`, zone `shopflow.local` | Route53, zone publique du cluster |
| [metrics-server](addons/metrics-server) | API `metrics.k8s.io` (HPA, `kubectl top`) | `kube-system` | `--kubelet-insecure-tls` | valeurs communes (2 réplicas, PDB) |
| [envoy-gateway](addons/envoy-gateway) | Contrôleur Gateway API (CRD comprises) et `Gateway` partagé | `envoy-gateway-system` | `Gateway` `shopflow`, HTTP en NodePort 30080 | `Gateway` `shopflow`, HTTP et HTTPS (wildcard Let's Encrypt) derrière un NLB public |
| [aws-load-balancer-controller](addons/aws-load-balancer-controller) | NLB des Services `loadBalancerClass: service.k8s.aws/nlb` | `kube-system` | non installé | NLB en cibles IP pour le `Gateway` |

## Organisation

```text
deploy/platform/addons/<add-on>/
├── addon.yaml            # nom, namespace, chart (dépôt, nom, version épinglée), manifests: true|false
│                         # ou addon.<profil>.yaml : add-on installé sur ce seul profil
├── values.yaml           # valeurs communes à tous les clusters
├── values-<profil>.yaml  # surcharge propre au profil (optionnelle)
└── manifests/<profil>/   # ressources complémentaires, ex. ClusterIssuer (une par profil si manifests: true)

deploy/platform/clusters/<cluster>/
└── <add-on>.yaml         # valeurs propres à un cluster (domaine, propriétaire DNS, région), optionnelles
```

Les valeurs s'appliquent dans l'ordre : communes, profil, cluster. Les manifestes sont par profil et ne
contiennent rien de propre à un cluster.

L'ApplicationSet `platform-addons` ([`05-platform.yaml`](../argocd/apps/05-platform.yaml)) croise la
liste des clusters avec les fichiers `addon.yaml` et `addon.<profil du cluster>.yaml`, et génère une Application `<add-on>-<cluster>` à
trois sources : le chart upstream, les valeurs de ce dépôt et, si `manifests: true`, le dossier
`manifests/<profil>`. Synchro automatique avec prune et self-heal ; les CRD de cert-manager sont
conservées si l'Application est supprimée.

## Opérations courantes

- **Mettre à jour un add-on** : changer `chart.version` dans son `addon.yaml`, relire le changelog
  upstream, laisser la CI installer la nouvelle version sur kind.
- **Ajouter un add-on** : créer son dossier (avec `addon.yaml`, ou `addon.<profil>.yaml` s'il ne
  concerne qu'un profil), ajouter son dépôt de charts et, s'il crée de nouveaux
  types de ressources cluster, les autoriser dans l'AppProject `platform`. Un chart OCI se déclare
  sans préfixe `oci://` et son registre s'ajoute dans `configs.repositories` des valeurs d'Argo CD
  (exemple : `docker.io/envoyproxy` pour envoy-gateway).
- **Ajouter un cluster** : créer si besoin `clusters/<cluster>/`, puis l'enregistrer dans Argo CD
  ([procédure](../argocd/README.md#clusters-distants-eks)). Le label `shopflow.io/profile` de son Secret
  suffit à lui donner ses add-ons.
- **Relire le rendu d'un profil** sans cluster : `./scripts/platform-render.sh aws-dev aws /tmp/render`
  produit, par add-on, ce qu'Argo CD appliquerait (chart, trois niveaux de valeurs, manifestes).

## Profil `aws` (EKS)

Prérequis Terraform (`infra/terraform/envs/dev`, module
[`platform-dns`](../../infra/terraform/modules/platform-dns)) :

- une zone Route53 publique par cluster (`var.domain_name`, ex. `dev.shopflow.example.com`), dont les
  serveurs de noms (output `dns_name_servers`) sont délégués depuis la zone parente ;
- deux rôles EKS Pod Identity, liés aux ServiceAccounts des charts :

| ServiceAccount | Droits Route53 |
| --- | --- |
| `external-dns/external-dns` | modifier et lister les enregistrements de la zone du cluster ; lister les zones |
| `cert-manager/cert-manager` | `UPSERT`/`DELETE` de `TXT` `_acme-challenge.*` dans la zone du cluster ; `GetChange` ; trouver la zone par nom |

Valeurs du cluster `aws-dev` : [`clusters/aws-dev`](clusters/aws-dev) (`domainFilters` égal à
`var.domain_name`, `txtOwnerId`, région, certificat wildcard du `Gateway`). Obtenir un certificat :

```yaml
apiVersion: cert-manager.io/v1
kind: Certificate
spec:
  secretName: catalog-tls
  dnsNames: [catalog.dev.shopflow.example.com]
  # letsencrypt-staging d'abord : les limites de débit de la production sont strictes.
  issuerRef: {group: cert-manager.io, kind: ClusterIssuer, name: letsencrypt-prod}
```

### Exposition HTTPS

```text
client ──TLS──▶ NLB public (cibles IP) ──TCP──▶ pods Envoy (listener https, wildcard) ──▶ HTTPRoute ──▶ service
```

- L'**AWS Load Balancer Controller** (rôle Pod Identity du module Terraform
  [`load-balancer-controller`](../../infra/terraform/modules/load-balancer-controller)) crée le NLB du
  Service Envoy, de classe `service.k8s.aws/nlb` : cibles IP, IP du client conservée, répartition
  inter-zones. Il ne touche à aucun autre Service (webhook de mutation désactivé) et ne crée pas
  d'IngressClass. Le VPC est trouvé par son tag `Name`.
- Le `Gateway` `shopflow` a deux listeners : `http` (80) et `https` (443, TLS terminé par Envoy). Le
  certificat `shopflow-gateway` (Secret `shopflow-gateway-tls`) couvre `dev.shopflow.example.com` et
  `*.dev.shopflow.example.com` ; il est déclaré dans
  [`clusters/aws-dev/cert-manager.yaml`](clusters/aws-dev/cert-manager.yaml) et renouvelé par
  cert-manager.
- Le listener `http` ne sert que la route `https-redirect` (301 vers HTTPS, tous noms et chemins) :
  il n'accepte que les routes du namespace du `Gateway`, un service ne peut donc pas s'exposer en clair.
- Une route de service s'attache au listener `https` avec `sectionName: https`, dans
  `deploy/helm/values/<service>/values-<cluster>.yaml` ; external-dns publie son nom vers le NLB.
  `scripts/helm-validate.sh` refuse une route sans nom ou sur un autre listener.

Vérifier après synchro :

```bash
kubectl -n envoy-gateway-system get certificate shopflow-gateway      # READY=True
kubectl -n envoy-gateway-system get gateway shopflow                   # PROGRAMMED=True, adresse du NLB
kubectl -n kube-system logs deploy/aws-load-balancer-controller | grep -i 'successfully deployed model'
curl -I http://api.dev.shopflow.example.com/api/catalog/v1/products     # 301 vers https
curl -v https://api.dev.shopflow.example.com/api/catalog/v1/products    # certificat Let's Encrypt
```

Monter de version le contrôleur : changer `chart.version` dans
[`addon.aws.yaml`](addons/aws-load-balancer-controller/addon.aws.yaml), remplacer
`iam-policy.json` du module Terraform par celle de la nouvelle version (`docs/install/iam_policy.json`
du projet amont) et `controller_version` dans `infra/terraform/envs/dev/main.tf`. La CI vérifie que la
version Terraform suit l'image rendue.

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

Le job `platform add-ons, aws profile (rendered)` rend les profils `aws` (cluster `aws-dev`) et
`local` avec `scripts/platform-render.sh`, valide le résultat avec kubeconform, puis vérifie le
câblage AWS : fournisseur `aws`, domaine et propriétaire TXT d'external-dns, vérification DNS-01 par
résolveurs publics, région, émetteurs Let's Encrypt en Route53, `Gateway` derrière un `LoadBalancer`,
ServiceAccounts identiques à ceux liés aux rôles par Terraform, domaine identique à celui de la zone.
Pour l'exposition : NLB de classe `service.k8s.aws/nlb` en cibles IP, listener `https` lié au Secret du
certificat wildcard, AWS Load Balancer Controller sans webhook de mutation des Services ni IngressClass,
nom du cluster et version de la politique IAM concordants avec Terraform. Le rendu `local` ne contient
pas l'add-on propre au profil `aws`.

Le job `platform add-ons on kind` applique aussi le `Gateway` et la redirection du profil `aws` (Service
ClusterIP, certificat de l'AC locale) : requête HTTPS servie, HTTP redirigé en 301, route de service
refusée sur le listener `http`. Il enregistre ensuite un cluster EKS fictif et vérifie que
`addon.aws.yaml` n'est pris que pour le profil `aws`.

## Limites connues

- `aws-dev` n'a pas encore de nœuds pour les applications : les nœuds EKS système portent le taint
  `CriticalAddonsOnly`, que seul l'aws-load-balancer-controller tolère parmi ces add-ons. Les autres
  attendent les nœuds de Karpenter, dont le contrôleur arrive avec J30f.
- `orders` et `inventory` attendent sur `aws-dev` un NATS (J30g), et `orders` le Secret
  `orders-database` tiré de Secrets Manager (J43).
- En local, le `Gateway` reste en HTTP.
