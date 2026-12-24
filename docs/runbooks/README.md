# Runbooks

Une procédure par alerte ou par opération d'exploitation. Chaque alerte Prometheus pointera vers son
runbook via l'annotation `runbook_url`.

| Runbook | Objet |
| --- | --- |
| [nats.md](nats.md) | Bus d'événements NATS JetStream sur EKS : état, perte de quorum, extension, montée de version |
| [slo-availability.md](slo-availability.md) | Alertes `<Service>AvailabilityBudgetBurn` : budget d'erreur de disponibilité (Sloth) |
| [slo-latency.md](slo-latency.md) | Alertes `<Service>LatencyBudgetBurn` : budget d'erreur de latence (250 ms) |
| [telemetry-pipeline.md](telemetry-pipeline.md) | Collectors OpenTelemetry, Tempo, Prometheus et Loki : export en échec, métriques absentes |
| [falco.md](falco.md) | Alertes Falco des conteneurs de services : qualifier, contenir, faux positifs |
| [jenkins.md](jenkins.md) | Jenkins sur Kubernetes : droits, secrets External Secrets, agents, sauvegarde |
