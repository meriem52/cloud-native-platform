# Runbook — Falco (`FalcoShopflowPackageManager`, `FalcoShopflowRuleTriggered`)

Falco surveille les appels système de chaque nœud. Les règles ShopFlow
([`addons/falco/values.yaml`](../../deploy/platform/addons/falco/values.yaml), `customRules`) ne visent que les
conteneurs des namespaces `shopflow-*` (hors `shopflow-data`). Décisions : [ADR 0017](../adr/0017-securite-a-l-execution.md).

| Règle | Signal | Sévérité |
| --- | --- | --- |
| `shopflow_shell_in_service_container` | un shell démarre dans un service (images sans shell pour Go) | warning |
| `shopflow_package_manager_in_service_container` | `apk`, `apt`, `pip`… dans un service | critical |
| `shopflow_write_outside_tmp_in_service_container` | écriture hors de `/tmp` (racine en lecture seule) | warning |

## 1. Lire l'événement

Grafana → *Explore* → Loki :

```logql
{k8s_namespace_name="falco"} |= "shopflow_" | json | line_format "{{.output}}"
```

L'événement donne le pod, l'image, la ligne de commande et le processus parent. Un `kubectl exec` a pour
parent `runc`/`containerd-shim` ; un shell lancé par l'application a le processus du service pour parent.

## 2. Qualifier

- **Intervention connue** (débogage avec `kubectl exec`) : vérifier dans le journal d'audit EKS
  (CloudWatch, `/aws/eks/<cluster>/cluster`, verbe `create` sur `pods/exec`) qui l'a faite ; classer.
- **Inconnue** : traiter comme une compromission.

## 3. Contenir (compromission)

1. Isoler le pod sans le détruire (preuves) : la NetworkPolicy `default-deny-all` s'applique à tout pod qui
   perd ses labels de service.

   ```bash
   kubectl -n shopflow-prod label pod <pod> app.kubernetes.io/name- app.kubernetes.io/instance-
   ```

   Le ReplicaSet recrée aussitôt un pod sain ; le pod suspect, détaché, n'a plus aucun flux réseau.
2. Copier ce qui est utile (`kubectl debug`, `kubectl cp`), puis supprimer le pod.
3. Vérifier l'image : `cosign verify` (voir [supply-chain.md](../security/supply-chain.md)). Une image non signée
   n'aurait pas dû être admise sur EKS (politique `shopflow-verify-images`).
4. Faire tourner les secrets du service (version du secret dans Secrets Manager, voir
   [ADR 0017](../adr/0017-securite-a-l-execution.md)).

## Faux positifs

Ajouter une exception ciblée (`exceptions` de la règle, par image et commande) dans `customRules`, jamais
désactiver la règle. La CI valide les règles (`falco -V`).
