# Expériences de chaos ShopFlow

Cadre : [ADR 0020](../adr/0020-chaos-engineering.md). Chaque expérience suit le même protocole, outillé par
`scripts/chaos-gameday.sh <expérience>` :

1. **État stable** : smoke test vert à travers la gateway.
2. **Charge** : k6 (`tests/load/shopflow.js`, 10 req/s) pendant toute l'expérience.
3. **Injection** au bout d'une minute (`deploy/chaos/<expérience>.yaml`), puis retrait.
4. **Retour à l'état stable** : Deployments sains, smoke test vert.
5. **Verdict** : l'hypothèse tient si les seuils k6 (dérivés des SLO) tiennent. Sinon, consigner l'écart
   ci-dessous et ouvrir un correctif.

Périmètre : namespaces annotés `chaos-mesh.org/inject=enabled` (dev, staging), jamais la prod.

## 1. Pod-kill d'orders — `pod-kill-orders`

- **Injection** : un pod `orders` tué (sans délai de grâce) toutes les 2 minutes.
- **Hypothèse** : le PDB et les réplicas gardent au moins un pod prêt, la gateway rejoue les requêtes
  idempotentes ; aucune commande perdue (outbox) ni stock réservé deux fois (déduplication côté
  inventory).
- **Observables** : `GatewayAvailabilityBudgetBurn` silencieuse, `http_req_failed` k6 < 0,1 %, nombre de
  commandes créées égal au nombre de réservations dans les journaux d'inventory.

## 2. Latence gateway → catalog — `network-delay-catalog`

- **Injection** : 200 ms ± 50 ms sur le trafic de catalog vers la gateway, 5 minutes.
- **Hypothèse** : le seuil p99 < 250 ms du scénario *browse* est franchi (attendu : l'expérience vérifie
  que la détection fonctionne), l'alerte de latence de la gateway se déclenche, les routes orders et
  inventory restent dans leurs seuils.
- **Observables** : `GatewayLatencyBudgetBurn` en *ticket*, p99 k6 par scénario, traces Tempo montrant le
  temps passé dans l'appel à catalog.

## 3. Partition inventory ↔ NATS — `nats-partition`

- **Injection** : inventory ne joint plus NATS pendant 3 minutes.
- **Hypothèse** : les commandes restent acceptées (orders publie via l'outbox, NATS reste joignable par
  orders), `/readyz` d'inventory échoue et retire ses pods du Service, le retard du consommateur monte puis
  se résorbe au retour du réseau, sans message perdu.
- **Observables** : `ShopflowConsumerLagHigh` éventuelle, métrique KEDA du retard, stock final cohérent
  avec les commandes passées.

## Journal

| Date | Expérience | Environnement | Résultat | Suite donnée |
| --- | --- | --- | --- | --- |
| 2026-12-24 | pod-kill (PodChaos) | kind (CI) | pod tué dans le namespace annoté uniquement | contrôle permanent en CI |
