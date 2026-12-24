# Runbook — budget d'erreur de disponibilité (`<Service>AvailabilityBudgetBurn`)

Alerte générée par Sloth depuis [`deploy/observability/slos/`](../../deploy/observability/slos/).
SLI : part des réponses HTTP 5xx dans `http_server_request_duration_seconds_count{job="shopflow/<service>"}`.
Objectifs : gateway 99,9 %, catalog, orders et inventory 99,5 % sur 30 jours.

| Sévérité | Fenêtres | Signification | Réponse |
| --- | --- | --- | --- |
| `critical` (page) | 5 min / 1 h, 30 min / 6 h | 2 % ou 5 % du budget mensuel brûlés en quelques heures | Astreinte immédiate |
| `warning` (ticket) | 2 h / 1 j, 6 h / 3 j | Dégradation lente, 10 % du budget sur plusieurs jours | Ticket pour l'équipe, jour ouvré |

Le ticket est masqué par Alertmanager tant que la page du même SLO est active (règle d'inhibition).

## 1. Mesurer

Tableau Grafana **ShopFlow — services (RED et SLO)**, variable `Service` sur le service en alerte :

- panneau *Errors* : le taux de 5xx monte-t-il d'un coup (déploiement, dépendance) ou progressivement (saturation) ?
- panneau *Budget d'erreur restant* : sous 0 %, le SLO du mois est déjà manqué ; geler les déploiements
  non correctifs du service (voir « Politique de budget » ci-dessous).

```bash
# Requêtes en erreur des 15 dernières minutes, par route
sum by (http_route, http_response_status_code) (
  rate(http_server_request_duration_seconds_count{job="shopflow/orders",http_response_status_code=~"5.."}[15m]))
```

## 2. Trouver la cause

1. **Un déploiement récent ?** `kubectl -n shopflow-<env> rollout history deploy/<service>` et l'historique de
   l'Application Argo CD `<service>-<env>`. S'il coïncide, revenir en arrière (étape 3).
2. **Une trace en erreur** : dans Grafana, *Explore* → Tempo, requête TraceQL
   `{ resource.service.name = "orders" && status = error }`. Le tail sampling conserve **toutes** les traces en
   erreur. La trace montre le saut fautif (base de données, NATS, service appelé).
3. **Les logs de cette trace** : depuis le span, bouton *Logs for this span* (Loki, filtré par `trace_id`).
4. **Les dépendances** : PostgreSQL (`kubectl -n shopflow-data get pods`, RDS dans la console AWS),
   NATS ([runbook NATS](nats.md)), quotas du nœud (`kubectl top pods -n shopflow-<env>`).

## 3. Atténuer

- Revenir à la version précédente : `git revert` du commit de promotion dans `deploy/helm/values/<service>/`,
  puis synchronisation Argo CD. En urgence : *History and rollback* dans l'Application Argo CD (l'auto-sync
  de dev la réécrira, prod est en synchronisation manuelle).
- Saturation : augmenter `autoscaling.maxReplicas` du service ; Karpenter fournit les nœuds.
- Dépendance en panne : le gateway renvoie 502/503 ; traiter la dépendance avec son runbook.

## 4. Clore

L'alerte se résout seule quand le taux sur la fenêtre courte repasse sous le seuil. Noter dans le ticket
la cause, le budget consommé (panneau *Budget d'erreur restant*) et l'action préventive.

## Politique de budget

Budget mensuel épuisé : seuls les correctifs de fiabilité sont promus en prod pour ce service jusqu'à
ce que le budget glissant redevienne positif.
