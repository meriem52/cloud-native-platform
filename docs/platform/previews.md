# Environnements de preview

Décision : [ADR 0022](../adr/0022-environnements-de-preview.md).

## Utilisation

1. Ouvrir une PR depuis une branche du dépôt et lui poser le label `preview`.
2. `preview-images.yml` publie les images `pr-<n>-<sha7>` ; l'ApplicationSet `shopflow-previews` crée, au
   plus 3 minutes plus tard, les Applications `pr-<n>-base`, `pr-<n>-catalog`, … dans `shopflow-pr-<n>`.
3. Chaque nouveau commit republie les images et redéploie à la nouvelle révision.
4. Retirer le label ou fermer la PR supprime l'environnement.

Accès : `https://pr-<n>.preview.<domaine>` sur EKS, ou en local :

```bash
kubectl -n shopflow-pr-<n> port-forward svc/gateway 8080:80
BASE_URL=http://localhost:8080 ./scripts/smoke-test.sh
```

## Prérequis du cluster

Le générateur lit les PR avec le Secret `argocd/github-token` (clé `token`, droit de lecture sur le dépôt) :
créé par `scripts/argocd-up.sh` à partir de `GITHUB_TOKEN` en local et en CI ; sur EKS, projeté depuis
Secrets Manager par un `ExternalSecret` dans le namespace `argocd`.
