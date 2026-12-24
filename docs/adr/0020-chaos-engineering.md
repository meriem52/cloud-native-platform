# ADR 0020 — Chaos engineering avec Chaos Mesh

- Statut : accepté
- Date : 2026-12-24

## Contexte

La résilience de ShopFlow repose sur des mécanismes jamais éprouvés ensemble en conditions réelles :
outbox et saga ([ADR 0003](0003-messagerie-nats-jetstream.md)), PDB, retries et délais de la gateway,
autoscaling sur la file. Un test qui ne s'exécute qu'en incident n'est pas un test.

## Décision

**Chaos Mesh** (add-on `chaos-mesh`, chart 2.8.10) sur tous les profils, démon `containerd`.

- **Périmètre fermé par défaut** : `enableFilterNamespace` ; seuls les namespaces annotés
  `chaos-mesh.org/inject=enabled` sont visés. L'ApplicationSet `shopflow-services` annote dev (et staging),
  et pose explicitement `disabled` sur la prod. Le tableau de bord exige le jeton RBAC de l'utilisateur.
- **Expériences versionnées** (`deploy/chaos/`), chacune avec son hypothèse : pod-kill d'`orders`, latence
  gateway → catalog, partition inventory ↔ NATS. Elles ne sont pas synchronisées par Argo CD : une journée
  de chaos est une action délibérée (`scripts/chaos-gameday.sh`), sous charge k6 et avec les seuils SLO
  comme critère de réussite.
- Protocole et journal des résultats : [docs/chaos/experiments.md](../chaos/experiments.md).
- Sur kind, la CI vérifie qu'un `PodChaos` tue un pod dans un namespace annoté et épargne un namespace
  non annoté.

## Alternatives écartées

- **Litmus** : catalogue plus large, mais plus lourd (portail, base) pour trois expériences.
- **AWS FIS** : pertinent pour les pannes d'infrastructure AWS (AZ, Spot), complémentaire et prévu hors
  périmètre de dev.

## Conséquences

- Le démon Chaos Mesh est privilégié sur chaque nœud : son namespace n'est pas soumis aux politiques
  ShopFlow, et Falco peut signaler ses actions pendant une expérience (attendu, à corréler).
