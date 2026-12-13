# ADR 0004 — Jenkins en complément de GitHub Actions

- Statut : accepté
- Date : 2026-12-13

## Contexte

GitHub Actions couvre l'intégration continue du dépôt. De nombreuses organisations exploitent toutefois
Jenkins, souvent auto-hébergé, pour des raisons de souveraineté, de coût ou d'accès à des réseaux
privés. La plateforme doit montrer comment l'opérer proprement.

## Décision

- Un `Jenkinsfile` **déclaratif** à la racine, exécuté par un job **multibranche** : une branche ou une
  PR égale un pipeline, sans configuration manuelle.
- Le contrôleur est **entièrement décrit en code** : image avec plugins déclarés, configuration JCasC,
  job créé par Job DSL. Aucune configuration faite à la main dans l'interface.
- Les étapes tournent dans des **conteneurs éphémères** (Docker en local, pods Kubernetes en J19b) :
  l'agent reste générique, les versions d'outils sont fixées dans le dépôt.
- GitHub Actions reste la porte d'entrée des PR ; il valide aussi le `Jenkinsfile` et la configuration
  JCasC pour qu'aucune régression Jenkins n'atteigne `main`.

## Conséquences

- Deux moteurs de CI à maintenir : les étapes doivent rester simples et appeler les mêmes commandes
  (`pre-commit`, `go test`, `pytest`, `docker build`, `scripts/smoke-test.sh`).
- Le contrôleur est jetable et reproductible : `JENKINS_HOME` ne contient que l'historique des builds.
