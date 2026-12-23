# Runbooks

Une procédure par alerte ou par opération d'exploitation. Chaque alerte Prometheus pointera vers son
runbook via l'annotation `runbook_url` (voir la phase P6 de la feuille de route).

| Runbook | Objet |
| --- | --- |
| [nats.md](nats.md) | Bus d'événements NATS JetStream sur EKS : état, perte de quorum, extension, montée de version |
