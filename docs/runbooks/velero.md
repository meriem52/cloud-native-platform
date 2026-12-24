# Runbook — Sauvegardes et reprise (Velero)

Alertes : `VeleroBackupFailed`, `VeleroDataBackupTooOld`, `VeleroDailyBackupTooOld`.
Objectifs et périmètre : [ADR 0021](../adr/0021-sauvegarde-et-reprise-velero.md) (RPO 1 h pour les données,
24 h pour l'état et `JENKINS_HOME` ; RTO 15 min par namespace, 1 h pour un cluster).

## État des sauvegardes

```bash
velero schedule get
velero backup get --selector velero.io/schedule-name=shopflow-data-hourly
velero backup describe <sauvegarde> --details
velero backup logs <sauvegarde> | grep -iE 'error|warn'
```

Causes fréquentes d'échec : droits IAM (rôle Pod Identity `velero/velero` absent ou modifié), quota
d'instantanés EBS, bucket inaccessible (clé KMS désactivée). Les journaux nomment l'appel AWS refusé.

## Restaurer un namespace

```bash
# Toujours d'abord dans un namespace jetable, pour vérifier le contenu.
velero restore create --from-backup <sauvegarde> \
  --include-namespaces shopflow-prod --namespace-mappings shopflow-prod:shopflow-restore-check
kubectl -n shopflow-restore-check get all
# Puis en place, Argo CD suspendu pour le namespace concerné (sinon il resynchronise pendant la restauration).
kubectl -n argocd patch application <service>-prod --type merge -p '{"spec":{"syncPolicy":null}}'
velero restore create --from-backup <sauvegarde> --include-namespaces shopflow-prod --existing-resource-policy update
```

## Restaurer JENKINS_HOME

```bash
kubectl -n jenkins scale statefulset jenkins --replicas=0
velero restore create --from-schedule jenkins-home --include-namespaces jenkins \
  --existing-resource-policy update
kubectl -n jenkins scale statefulset jenkins --replicas=1
```

## Reconstruire le cluster (perte totale)

1. `terraform apply` dans `infra/terraform/envs/dev` (le bucket et les instantanés survivent au cluster).
2. Enregistrer le cluster dans Argo CD (`scripts/argocd-cluster-add.sh`) : les add-ons, dont Velero, se
   réinstallent ; Velero relit les sauvegardes existantes du bucket.
3. Restaurer `shopflow-data` puis `jenkins` depuis les dernières sauvegardes ; les services sont recréés
   par Argo CD, la base `orders` vient de RDS.
4. Mesurer le temps total et le noter dans l'exercice de reprise.

## Exercice de reprise (mensuel)

Restaurer la dernière sauvegarde quotidienne de `shopflow-prod` dans `shopflow-restore-drill`, vérifier
que les objets attendus sont là, chronométrer, puis supprimer le namespace. Un RTO mesuré au-delà de
l'objectif ouvre un ticket.
