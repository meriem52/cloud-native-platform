# Add-ons plateforme (GitOps)

Briques de cluster partagées par les services, déployées par Argo CD depuis ce dépôt
([ADR 0006](../../docs/adr/0006-add-ons-plateforme-en-gitops.md),
[ADR 0008](../../docs/adr/0008-dns-et-certificats-sur-aws.md),
[ADR 0009](../../docs/adr/0009-exposition-https-sur-eks.md),
[ADR 0011](../../docs/adr/0011-noeuds-applicatifs-avec-karpenter.md) et
[ADR 0012](../../docs/adr/0012-nats-jetstream-sur-eks.md) pour AWS).

| Add-on | Rôle | Namespace | Profil `local` (kind) | Profil `aws` (EKS) |
| --- | --- | --- | --- | --- |
| [cert-manager](addons/cert-manager) | Émission et renouvellement des certificats TLS | `cert-manager` | AC interne `shopflow-local-ca` | Let's Encrypt `letsencrypt-staging` / `letsencrypt-prod`, DNS-01 Route53 |
| [external-dns](addons/external-dns) | Enregistrements DNS depuis les Services, Ingress et HTTPRoute | `external-dns` | fournisseur `inmemory`, zone `shopflow.local` | Route53, zone publique du cluster |
| [metrics-server](addons/metrics-server) | API `metrics.k8s.io` (HPA, `kubectl top`) | `kube-system` | `--kubelet-insecure-tls` | valeurs communes (2 réplicas, PDB) |
| [envoy-gateway](addons/envoy-gateway) | Contrôleur Gateway API (CRD comprises) et `Gateway` partagé | `envoy-gateway-system` | `Gateway` `shopflow`, HTTP en NodePort 30080 | `Gateway` `shopflow`, HTTP et HTTPS (wildcard Let's Encrypt) derrière un NLB public |
| [aws-load-balancer-controller](addons/aws-load-balancer-controller) | NLB des Services `loadBalancerClass: service.k8s.aws/nlb` | `kube-system` | non installé | NLB en cibles IP pour le `Gateway` |
| [karpenter](addons/karpenter) | Nœuds EC2 des applications, créés et retirés à la demande | `kube-system` | non installé | `NodePool` `default` (Spot et à la demande, arm64 et amd64) |
| [nats](addons/nats) | Bus d'événements JetStream des services | `shopflow-data` | non installé (NATS éphémère de [`deploy/dev`](../dev/data.yaml)) | 3 serveurs, un par zone, volumes EBS gp3 chiffrés |
| [otel-agent](addons/otel-agent) | Collector OpenTelemetry par nœud : OTLP des services, logs des conteneurs, attributs Kubernetes | `observability` | valeurs communes | valeurs communes |
| [otel-gateway](addons/otel-gateway) | Collector central : tail sampling, export vers Tempo, Prometheus et Loki | `observability` | 2 réplicas | 2 réplicas, PDB |
| [kube-prometheus-stack](addons/kube-prometheus-stack) | Prometheus (récepteur OTLP), Alertmanager, Grafana, règles SLO et tableaux de bord | `observability` | rétention 1 j, volume 3 Gi | 2 Prometheus, 3 Alertmanager, EBS chiffré |
| [loki](addons/loki) | Logs (ingestion OTLP), corrélés aux traces par `trace_id` | `observability` | monolithique, disque local | monolithique, EBS chiffré |
| [tempo](addons/tempo) | Traces, métriques de graphe de services vers Prometheus | `observability` | monolithique, disque local | monolithique, EBS chiffré |
| [kyverno](addons/kyverno) | Admission : pods non root, ressources déclarées, registres autorisés, images signées ([ADR 0016](../../docs/adr/0016-politiques-d-admission-kyverno.md)) | `kyverno` | 1 réplica, signatures en `Audit` | 3 réplicas, signatures et SBOM exigés (`Deny`) |
| [external-secrets](addons/external-secrets) | Secrets des services projetés depuis le magasin du cluster ([ADR 0017](../../docs/adr/0017-securite-a-l-execution.md)) | `external-secrets` | magasin `fake` (identifiants de dev) | AWS Secrets Manager, Pod Identity |
| [falco](addons/falco) | Détection à l'exécution : shell, paquets, écritures dans les conteneurs de services | `falco` | sonde eBPF moderne | sonde eBPF moderne |
| [argo-rollouts](addons/argo-rollouts) | Canary des services piloté par l'analyse Prometheus ([ADR 0018](../../docs/adr/0018-livraison-progressive-argo-rollouts.md)) | `argo-rollouts` | 1 réplica | 2 réplicas, PDB |
| [keda](addons/keda) | Mise à l'échelle sur événements : retard des consommateurs JetStream ([ADR 0019](../../docs/adr/0019-autoscaling-evenementiel-keda.md)) | `keda` | 1 réplica | 2 réplicas, PDB |
| [chaos-mesh](addons/chaos-mesh) | Expériences de panne dans les namespaces annotés ([ADR 0020](../../docs/adr/0020-chaos-engineering.md)) | `chaos-mesh` | démon containerd | démon containerd |
| [velero](addons/velero) | Sauvegarde de l'état et des volumes, plan de reprise ([ADR 0021](../../docs/adr/0021-sauvegarde-et-reprise-velero.md)) | `velero` | non installé | S3 chiffré KMS, instantanés EBS, Pod Identity |
| [opencost](addons/opencost) | Coût des charges par équipe, service et namespace ([ADR 0024](../../docs/adr/0024-finops-opencost.md)) | `opencost` | prix par défaut | tarifs publics AWS |
| [crossplane](addons/crossplane) | Bases PostgreSQL en libre-service (`PostgreSQLInstance`, [ADR 0025](../../docs/adr/0025-bases-en-libre-service-crossplane.md)) | `crossplane-system` | non installé (API testée en CI) | fournisseur AWS RDS, Pod Identity |

## Organisation

```text
deploy/platform/addons/<add-on>/
├── addon.yaml            # nom, namespace, chart (dépôt, nom, version épinglée), manifests: true|false,
│                         # clusterManifests: true si l'add-on a des manifestes par cluster,
│                         # commonManifests: true pour manifests/common, appliqué sur tous les profils
│                         # ou addon.<profil>.yaml : add-on installé sur ce seul profil
├── values.yaml           # valeurs communes à tous les clusters
├── values-<profil>.yaml  # surcharge propre au profil (optionnelle)
├── manifests/common/     # ressources de tous les profils (si commonManifests: true)
└── manifests/<profil>/   # ressources complémentaires, ex. ClusterIssuer (une par profil si manifests: true)

deploy/platform/clusters/<cluster>/
├── <add-on>.yaml         # valeurs propres à un cluster (domaine, propriétaire DNS, région), optionnelles
└── manifests/<add-on>/   # ressources propres à un cluster, ex. EC2NodeClass (si clusterManifests: true)
```

Les valeurs s'appliquent dans l'ordre : communes, profil, cluster. Les manifestes d'un profil ne contiennent
rien de propre à un cluster ; ce qui l'est va dans `clusters/<cluster>/manifests/<add-on>/`.

L'ApplicationSet `platform-addons` ([`05-platform.yaml`](../argocd/apps/05-platform.yaml)) croise la liste
des clusters avec les fichiers `addon.yaml` et `addon.<profil du cluster>.yaml`, et génère une Application
`<add-on>-<cluster>` à plusieurs sources : le chart upstream, les valeurs de ce dépôt et, selon `manifests`
et `clusterManifests`, les dossiers de manifestes du profil et du cluster. Synchro automatique avec prune et
self-heal ; les CRD de cert-manager sont conservées si l'Application est supprimée.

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

### Nœuds applicatifs (Karpenter)

```text
pod Pending ──▶ Karpenter (nœuds système) ──▶ EC2 Fleet ──▶ nœud node.shopflow.io/pool=apps
EventBridge ──▶ SQS shopflow-dev-karpenter ──▶ drain avant une interruption Spot
```

- Les nœuds système portent le taint `CriticalAddonsOnly` : seuls CoreDNS, Karpenter et
  l'aws-load-balancer-controller y tournent. Tout autre pod déclenche la création d'un nœud Karpenter.
- [`NodePool` `default`](addons/karpenter/manifests/aws/nodepool.yaml) (profil) : types d'instances, limites
  (32 vCPU, 128 Gio), consolidation après 5 minutes, un nœud perturbé à la fois.
- [`EC2NodeClass` `default`](clusters/aws-dev/manifests/karpenter/ec2nodeclass.yaml) (cluster) : AMI AL2023
  épinglée, rôle `shopflow-dev-karpenter-node`, sous-réseaux et groupe de sécurité trouvés par le tag
  `karpenter.sh/discovery`, disque chiffré, IMDSv2 inaccessible aux pods.
- Droits du contrôleur : module Terraform [`karpenter`](../../infra/terraform/modules/karpenter).

Prérequis, une fois par compte n'ayant jamais utilisé Spot :
`aws iam create-service-linked-role --aws-service-name spot.amazonaws.com`.

```bash
kubectl get ec2nodeclass,nodepool                 # READY=True
kubectl get nodeclaims -o wide                    # type, zone et mode d'achat de chaque nœud
kubectl -n kube-system logs deploy/karpenter | grep -E 'launched|disrupting'
```

- **Mettre à jour l'AMI** : changer `alias` dans l'`EC2NodeClass`
  ([versions](https://github.com/awslabs/amazon-eks-ami/releases)) ; les nœuds sont remplacés un par un.
- **Monter Karpenter de version** : lire le guide de mise à jour amont, changer `chart.version` dans
  [`addon.aws.yaml`](addons/karpenter/addon.aws.yaml), remplacer les fichiers `policies/` du module Terraform
  par ceux du `cloudformation.yaml` de la nouvelle version et `controller_version` dans
  `infra/terraform/envs/dev/main.tf`. Appliquer Terraform avant la synchro.
- **Détruire l'environnement** : suspendre la synchro de `karpenter-aws-dev`, puis
  `kubectl delete nodepool --all` et attendre la fin des `NodeClaim` avant `terraform destroy`. Les instances
  de Karpenter ne sont pas dans l'état Terraform et resteraient facturées.

### Bus d'événements (NATS JetStream)

```text
orders (outbox) ──▶ nats.shopflow-data:4222 ──▶ stream ORDERS, 3 copies ──▶ inventory
                    nats-0 (zone a) · nats-1 (zone b) · nats-2 (zone c), un volume EBS chacun
```

- Le quorum (2 serveurs sur 3) tient à la perte d'un nœud Spot ou d'une zone. Les serveurs sont répartis
  par zone (`minDomains: 3`) et le PDB n'en laisse partir qu'un à la fois.
- `orders` possède le stream et choisit son nombre de copies : `NATS_STREAM_REPLICAS`, à 3 dans
  [`values-aws-dev.yaml`](../helm/values/orders/values-aws-dev.yaml), à 1 ailleurs.
- La StorageClass `shopflow-data` (gp3, chiffrée, extensible) garde le volume si le PVC est supprimé. Le
  driver EBS CSI et son rôle Pod Identity viennent du module Terraform
  [`eks`](../../infra/terraform/modules/eks), à appliquer avant la synchro.
- La NetworkPolicy n'admet que les pods `orders` et `inventory` sur le port 4222.
- Exploitation (état, extension, montée de version, suppression) :
  [runbook NATS](../../docs/runbooks/nats.md).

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
nom du cluster et version de la politique IAM concordants avec Terraform. Pour Karpenter : contrôleur sur
les nœuds système, noms du rôle, de la file SQS et des tags de découverte dérivés du nom du cluster, AMI
épinglée, version des politiques IAM. Le rendu `local` ne contient pas les add-ons propres au profil `aws`.

Le job `platform add-ons on kind` applique aussi le `Gateway` et la redirection du profil `aws` (Service
ClusterIP, certificat de l'AC locale) : requête HTTPS servie, HTTP redirigé en 301, route de service
refusée sur le listener `http`. Il fait valider le `NodePool` et l'`EC2NodeClass` par les CRD de Karpenter
(règles CEL, valeurs par défaut), sans contrôleur ni nœud. Il enregistre ensuite un cluster EKS fictif et vérifie que
`addon.aws.yaml` n'est pris que pour le profil `aws`.

Le job `NATS JetStream on kind (3 zones)` applique l'add-on `nats` tel que rendu pour `aws-dev` (volumes
locaux à la place d'EBS) avec les vrais services `orders` et `inventory`, puis lance
[`scripts/nats-e2e.sh`](../../scripts/nats-e2e.sh) : un serveur par zone, commande confirmée par la saga,
stream à trois copies synchronisées, pod étranger bloqué, perte brutale du leader puis redémarrage de tous
les serveurs sans message perdu.

Le même job lance enfin [`scripts/delivery-e2e.sh`](../../scripts/delivery-e2e.sh) sur les objets rendus
par le chart des services : un `Rollout` reprend un Deployment (`workloadRef`) et le réduit à zéro, puis
un canary complet avec `AnalysisRun` réussie ; un `ScaledObject` KEDA crée son HPA ; un `PodChaos` tue un
pod dans un namespace annoté et épargne un namespace non annoté ; les expériences de `deploy/chaos` sont
acceptées par l'API.

## Limites connues

- Le lancement réel d'un nœud par Karpenter n'est pas testé en CI (aucun compte AWS).
- La création de volumes EBS n'est pas testée en CI, pour la même raison.
- NATS n'a ni authentification ni TLS : seule la NetworkPolicy protège le bus (appliquée sur `aws-dev` par
  l'agent NetworkPolicy du VPC CNI, ADR 0017).
- En local, le `Gateway` reste en HTTP.
- Velero n'est installé que sur EKS : sauvegarde, instantanés EBS et restauration ne sont pas testés en CI.
- Crossplane ne crée pas de vraie base en CI (pas de compte AWS) : seule l'API `PostgreSQLInstance` est
  vérifiée sur kind ; l'EnvironmentConfig des clusters attend la sortie Terraform réelle.
- Le cluster `aws-staging` est rendu et validé comme `aws-dev`, sans déploiement réel.
- Le déclencheur JetStream de KEDA n'est pas exercé sur kind (pas de NATS dans ce job) ; il l'est par sa
  seule configuration rendue.

## Observabilité

Les tableaux de bord, les règles SLO et les alertes de la chaîne sont dans
[`addons/kube-prometheus-stack/manifests/common`](addons/kube-prometheus-stack/manifests/common) (option
`commonManifests: true` de `addon.yaml` : appliqués sur tous les profils). Ils sont **générés** :

```bash
python3 tools/observability/dashboards.py   # source des tableaux de bord
./scripts/observability-generate.sh         # JSON, ConfigMaps et PrometheusRule Sloth
./scripts/observability-check.sh            # ce que fait la CI : dérive, promtool, amtool
```

Accès local :

```bash
kubectl -n observability port-forward svc/kps-grafana 3000:80
kubectl -n observability get secret kps-grafana -o jsonpath='{.data.admin-password}' | base64 -d
```

Décisions : [ADR 0014](../../docs/adr/0014-pipeline-observabilite.md). Runbooks : [`docs/runbooks`](../../docs/runbooks).
