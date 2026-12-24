# ADR 0014 — Pipeline d'observabilité : collectors OpenTelemetry, Prometheus, Loki, Tempo et SLO as code

- Statut : accepté
- Date : 2026-12-24

## Contexte

Les services exportent traces et métriques en OTLP ([ADR 0013](0013-opentelemetry.md)) et écrivent des
logs JSON qui portent `trace_id`. Il faut les collecter, les stocker, les relier entre eux et en tirer des
alertes qui mesurent ce que vit l'utilisateur, pas l'état des pods. Tout doit rester déclaratif (GitOps),
vérifiable en CI et identique entre kind et EKS, au dimensionnement près.

## Décision

**Collecte en deux étages** (chart `opentelemetry-collector`, image contrib) :

- `otel-agent`, DaemonSet : reçoit l'OTLP des pods du nœud (Service en `internalTrafficPolicy: Local`, pas de
  saut réseau entre nœuds), lit les logs des conteneurs (`file_log`), ajoute les attributs Kubernetes
  (`k8s_attributes`) et le nom du cluster.
- `otel-gateway`, Deployment à 2 réplicas avec PDB : **tail sampling** (toutes les traces en erreur, toutes
  celles de plus de 300 ms, 10 % du reste), puis export vers les backends. L'agent répartit les spans par
  `trace_id` (exporteur `loadbalancing` sur un Service headless) : toutes les spans d'une trace atteignent le
  même réplica, condition d'un échantillonnage cohérent.
- Les services ne connaissent que l'agent ; changer de backend ne touche aucune image.

**Stockage** :

- Métriques : **Prometheus** de kube-prometheus-stack, avec son récepteur OTLP natif
  (`/api/v1/otlp`) et le stockage des exemplars. Le label `job` vaut `service.namespace/service.name`
  (`shopflow/orders`). Prometheus scrape aussi l'infrastructure (kube-state-metrics, node-exporter, kubelet).
- Traces : **Tempo** (monolithique), dont le *metrics generator* écrit les métriques de graphe de services et de
  spans dans Prometheus (remote write).
- Logs : **Loki** (monolithique), ingestion OTLP native ; `service.name`, `service.namespace`,
  `k8s.namespace.name` et `k8s.container.name` sont les seuls labels indexés (cardinalité bornée).
- Profil `local` : stockage sur disque, rétention d'un jour. Profil `aws` : volumes EBS chiffrés et répliques.
  Le passage de Loki et Tempo sur S3 (IRSA/Pod Identity) est prévu avant tout volume de production.

**Corrélation** : datasources Grafana provisionnées avec des uid fixes ; exemplars Prometheus → Tempo,
spans Tempo → logs Loki (par `trace_id`) et → métriques, champ dérivé Loki `trace_id` → Tempo.

**As code, vérifié en CI** :

- SLO : spécifications **Sloth** par service (disponibilité et latence 250 ms), générées en `PrometheusRule`
  avec des alertes multi-fenêtres et multi-burn-rate (page à 2 % et 5 % du budget, ticket à 10 %).
- Tableaux de bord : générés par `tools/observability/dashboards.py` (RED + SLO par service, USE par nœud),
  livrés en ConfigMaps `grafana_dashboard` lues par le sidecar de Grafana.
- `scripts/observability-generate.sh` produit ces artefacts ; la CI les régénère et refuse toute dérive, exécute
  `promtool check rules`, des tests unitaires d'alertes (`promtool test rules`), `amtool check-config` et des tests
  de routage. Les configurations des collectors sont validées par `otelcol-contrib validate`. Sur kind, la CI
  envoie traces, métriques et logs avec `telemetrygen` et vérifie leur arrivée dans les trois backends.
- Alertmanager : page (`critical`) vers l'astreinte, ticket (`warning`) vers l'équipe, ticket inhibé par la page
  du même SLO. Les receivers n'ont pas d'intégration dans Git : les URL et jetons viendront d'External Secrets.
- Chaque alerte porte un `runbook_url` vers `docs/runbooks/`.

## Alternatives écartées

- **Scrape Prometheus des services** (`/metrics` + ServiceMonitor) : deux protocoles à maintenir et pas
  d'exemplars reliés aux traces sans travail supplémentaire. OTLP partout est plus simple.
- **Échantillonnage en tête** (dans les SDK) : moins coûteux, mais perd les traces en erreur rares, celles
  qui comptent le plus.
- **Grafana Mimir / Loki et Tempo distribués** : justifiés à plus grande échelle ; les modes monolithiques
  suffisent et se migrent sans changer les collectors.
- **Offre managée** (Amazon Managed Prometheus, Grafana Cloud…) : coût récurrent et dépendance à un compte ;
  le pipeline OTLP permet d'y basculer en changeant les exporteurs du gateway.

## Conséquences

- Une panne du pipeline rend les alertes SLO muettes : des alertes dédiées
  (`OtelCollectorDown`, `OtelCollectorExportFailures`, `ShopflowMetricsMissing`) et Watchdog le couvrent.
- La boucle locale Tilt désactive le SDK (`OTEL_SDK_DISABLED=true`) : pas de collector à lancer pour coder.
- La stack consomme environ 2 Go de mémoire sur kind ; c'est le premier poste à surveiller sur un petit cluster.
