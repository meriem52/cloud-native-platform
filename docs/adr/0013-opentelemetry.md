# ADR 0013 — OpenTelemetry comme seul standard de télémétrie applicative

- Statut : accepté
- Date : 2026-12-24

## Contexte

Les quatre services écrivent des logs JSON, mais rien ne relie une requête du gateway à l'événement
`orders.created`, à la réservation d'`inventory` puis à la confirmation de la commande. Le chemin est
asynchrone (outbox PostgreSQL, puis NATS JetStream) : une instrumentation HTTP seule s'arrête au premier
saut. Il faut aussi des métriques RED par service pour les SLO à venir.

## Décision

- **SDK OpenTelemetry** dans chaque service (Go et Python), configuré uniquement par les variables
  standard `OTEL_*`. Sans `OTEL_EXPORTER_OTLP_ENDPOINT`, rien n'est exporté mais le contexte W3C est
  toujours propagé : un service ne casse jamais une trace qui le traverse.
- **Export OTLP/HTTP** vers le collector du nœud (ADR suivante) : les services ne connaissent aucun
  backend (Tempo, Prometheus, Loki).
- **Propagation de bout en bout** : `traceparent` dans les en-têtes HTTP (gateway → services) et dans les
  en-têtes NATS (producteur → consommateur). Pour l'outbox, le contexte de la requête est **stocké avec
  l'événement** (colonne `trace_context`, migration 000003) : le relais, qui tourne en tâche de fond,
  publie l'événement dans la trace d'origine.
- **Métriques** : `http.server.request.duration` (instrumentation HTTP standard, base des SLO), plus des
  compteurs métier `shopflow.orders.inventory_results` et `shopflow.inventory.reservations`.
- **Logs corrélés** : `trace_id` et `span_id` ajoutés à chaque ligne de log émise dans un span (handler
  slog en Go, filtre logging en Python).
- Les sondes `/healthz` et `/readyz` ne sont pas tracées. Le nom des spans serveur est le motif de route
  (`GET /v1/orders/{id}`) : cardinalité bornée.
- Le package Go `internal/telemetry` est **copié** dans chaque service (chaque image se construit depuis
  son dossier) ; un hook pre-commit vérifie que les copies sont identiques.

## Alternatives écartées

| Option | Raison |
| --- | --- |
| Client Prometheus + Jaeger dans le code | Deux SDK, couplage aux backends, pas de logs corrélés |
| Instrumentation automatique par eBPF / opérateur | Ne voit pas l'outbox ni les en-têtes NATS : la trace s'arrêterait à l'outbox |
| Module Go partagé (`replace`) | Casse le contexte de build par service des images ; la copie vérifiée est plus simple |

## Conséquences

- Une trace couvre `gateway → orders → outbox → NATS → inventory → NATS → orders`.
- Le surcoût est nul sans collector ; l'échantillonnage final est fait par le collector (tail-based).
