# Runbook — NATS JetStream (`shopflow-data`)

Trois serveurs (`nats-0` à `nats-2`), un par zone, avec un volume EBS chacun. Décisions :
[ADR 0012](../adr/0012-nats-jetstream-sur-eks.md).

## Consulter l'état

```bash
kubectl -n shopflow-data get pods,pvc -o wide
kubectl -n shopflow-data logs nats-0 -c nats --tail=50

# Client temporaire, avec le label d'un service autorisé par la NetworkPolicy
kubectl -n shopflow-dev run nats-box --rm -it --restart=Never --image=natsio/nats-box:0.20.2 \
  --labels=app.kubernetes.io/name=orders --env=NATS_URL=nats://nats.shopflow-data.svc.cluster.local:4222 -- sh
nats stream info ORDERS                               # leader et copies : « current » attendu sur les deux autres
nats consumer info ORDERS inventory-order-created     # messages en attente et non acquittés
```

## Un serveur est absent

Le service continue avec deux serveurs sur trois. Chercher la cause avec `kubectl describe pod` :

- `Pending`, `volume node affinity conflict` : pas de nœud dans la zone du volume. Vérifier Karpenter
  (`kubectl get nodeclaims`) et la capacité de la zone.
- `Pending`, PVC non lié : driver EBS CSI ou ses droits
  (`kubectl -n kube-system logs deploy/ebs-csi-controller -c ebs-plugin`).

Ne pas supprimer un second serveur tant que le premier n'est pas `Ready` et ses copies à jour.

## Perte du quorum (deux serveurs absents)

Les publications échouent (`no response from stream`). Les commandes restent acceptées et leurs événements
attendent dans la table `outbox`. Rétablir les serveurs avec leurs volumes suffit : les événements
partent seuls. Contrôle côté base, qui doit revenir à 0 :

```sql
SELECT count(*) FROM outbox WHERE published_at IS NULL;
```

## Agrandir les volumes

`volumeClaimTemplates` est immuable : l'ordre compte.

1. Suspendre la synchro automatique de `nats-aws-dev`.
2. Agrandir chaque PVC : `kubectl -n shopflow-data patch pvc nats-js-nats-0 --type=merge -p '{"spec":{"resources":{"requests":{"storage":"20Gi"}}}}'`,
   puis `nats-1` et `nats-2`.
3. Retirer le StatefulSet sans toucher aux pods : `kubectl -n shopflow-data delete statefulset nats --cascade=orphan`.
4. Fusionner la nouvelle taille (`pvc.size` et `maxSize`) dans
   [`values.yaml`](../../deploy/platform/addons/nats/values.yaml), puis réactiver la synchro.

## Monter de version

Dans la même PR : `chart.version` dans [`addon.aws.yaml`](../../deploy/platform/addons/nats/addon.aws.yaml) et le
tag de l'image `nats` dans `compose.yaml`, `deploy/dev/data.yaml`, `.github/workflows/_python-service.yml` et les
tests d'intégration d'`orders`. Relire les notes de version : un retour en arrière n'est pas toujours possible
une fois le format de stockage migré. Les serveurs sont remplacés un par un.

## Supprimer les données

Les volumes survivent au PVC et à l'add-on (`Retain`). Après avoir vérifié qu'ils ne servent plus :
supprimer les PVC, puis les PV `Released` de la StorageClass `shopflow-data`, puis les volumes EBS correspondants.
