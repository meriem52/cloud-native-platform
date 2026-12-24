# ADR 0027 — Analyse des commandes : projection du stream ORDERS dans DuckDB

- Statut : accepté
- Date : 2026-12-24

## Contexte

Les questions métier (chiffre d'affaires confirmé, taux de rejet de la saga, meilleures ventes, série
quotidienne) demandaient de croiser la base d'orders et l'état de la saga. Interroger PostgreSQL
d'orders depuis un autre service couplerait les schémas et chargerait la base transactionnelle ; un
entrepôt de données (Redshift, BigQuery, ClickHouse) serait disproportionné pour ce volume.

## Décision

- **Service `analytics`** (Python, FastAPI) en lecture seule, avec **DuckDB** embarqué : moteur SQL
  colonne, sans serveur, dans le processus.
- **Le stream est la source de vérité** : au démarrage, un consumer JetStream **ordonné et éphémère**
  rejoue `ORDERS` (rétention 7 jours) depuis le premier message, puis suit les nouveaux. Aucun consumer
  durable, aucun volume persistant, rien à sauvegarder : la base est en mémoire et chaque réplique
  reconstruit la sienne.
- **Événements** : `orders.created` (commande, lignes, montant), `orders.inventory.reserved` et
  `orders.inventory.rejected` (issue). Chaque événement est un upsert par identifiant de commande :
  rejouer ou recevoir deux fois ne change pas le résultat.
- **Readiness** à 503 tant que le rejeu n'est pas terminé (`num_pending` à zéro) : une réplique ne
  reçoit pas de trafic avec des chiffres partiels.
- DuckDB est borné (`memory_limit`, `threads`) sous les limites du conteneur, et déborde dans `/tmp`
  (emptyDir) au-delà.
- API exposée par le gateway sous `/api/analytics/` ; contrat OpenAPI généré depuis le code, un test
  échoue s'il n'est plus à jour.

## Conséquences

- L'historique analysé est celui du stream (7 jours). Une analyse plus longue demanderait d'exporter
  la projection (DuckDB écrit du Parquet) vers S3, ou d'allonger la rétention du stream.
- Le temps de démarrage croît avec le stream ; à ce volume (quelques milliers d'événements par jour),
  le rejeu prend quelques secondes.
- Les répliques sont cohérentes à terme, pas instantanément : deux requêtes successives peuvent tomber
  sur deux répliques à quelques millisecondes d'écart.
