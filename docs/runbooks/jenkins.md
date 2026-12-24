# Runbook — Jenkins sur Kubernetes

Contrôleur décrit par [`ci/jenkins/kubernetes/values.yaml`](../../ci/jenkins/kubernetes/values.yaml) (JCasC),
agents éphémères. Décisions : [ADR 0004](../adr/0004-jenkins-en-complement-de-github-actions.md),
[ADR 0017](../adr/0017-securite-a-l-execution.md).

## Droits

| Qui | Droits |
| --- | --- |
| compte `admin`, groupe `shopflow-admins` | administration |
| groupe `shopflow-developers` | lire, lancer, annuler et rejouer les builds, voir le workspace |
| tout autre compte authentifié | lecture |
| anonyme | aucun |

## Secrets

Sur EKS, `jenkins-admin` et `github-promotion` viennent d'AWS Secrets Manager (`shopflow-ci/jenkins`) par
External Secrets ([`external-secrets.yaml`](../../ci/jenkins/kubernetes/external-secrets.yaml)). Le jeton
GitHub devient le credential `github-promotion` grâce au plugin *kubernetes-credentials-provider*.

Rotation :

```bash
aws secretsmanager put-secret-value --secret-id shopflow-ci/jenkins --secret-string file://jenkins.json
kubectl -n jenkins annotate externalsecret jenkins-admin github-promotion force-sync="$(date +%s)" --overwrite
kubectl -n jenkins rollout restart statefulset/jenkins   # le mot de passe admin n'est lu qu'au démarrage
```

## Agents

- `go` et `python` : non root, seccomp `RuntimeDefault`, ressources bornées.
- `image-builder` : BuildKit rootless (uid 1000, jamais `privileged`, pas de socket Docker). Seuls ses profils
  seccomp et AppArmor sont `Unconfined`, exigence des espaces de noms utilisateur imbriqués.
- Un pod agent bloqué en `Terminating` : `kubectl -n jenkins delete pod <pod> --grace-period=0 --force`.

## Sauvegarde de `JENKINS_HOME`

Le volume du contrôleur est sauvegardé par Velero (planification `jenkins-home`, voir
[velero.md](velero.md)). Restauration :

```bash
velero restore create --from-schedule jenkins-home --include-namespaces jenkins
```
