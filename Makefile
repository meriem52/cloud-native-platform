SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

.PHONY: help bootstrap lint lint-yaml lint-md lint-actions secrets up down logs smoke kind-up kind-down kind-load dev dev-ci

help: ## Affiche cette aide
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-16s\033[0m %s\n", $$1, $$2}'

bootstrap: ## Installe les hooks pre-commit
	pre-commit install --install-hooks

lint: ## Lance tous les contrôles pre-commit sur le dépôt
	pre-commit run --all-files

lint-yaml: ## Vérifie les fichiers YAML
	pre-commit run yamllint --all-files

lint-md: ## Vérifie le Markdown
	pre-commit run markdownlint --all-files

lint-actions: ## Vérifie les workflows GitHub Actions
	pre-commit run actionlint --all-files

secrets: ## Recherche de secrets dans le dépôt
	pre-commit run gitleaks --all-files

up: ## Démarre la stack locale complète (build + attente des healthchecks)
	docker compose up --build --wait

down: ## Arrête la stack locale et supprime ses volumes
	docker compose down -v

logs: ## Suit les logs de la stack locale
	docker compose logs -f

smoke: ## Lance le smoke test de bout en bout contre la stack locale
	./scripts/smoke-test.sh

kind-up: ## Crée le cluster kind local (registre localhost:5001 + ingress-nginx)
	./scripts/kind-up.sh

kind-load: ## Construit et pousse les images des services dans le registre du cluster
	./scripts/kind-load.sh

kind-down: ## Supprime le cluster kind et le registre local
	./scripts/kind-down.sh

dev: ## Boucle de dev interne sur kind avec Tilt (rebuild + redeploy à chaque modification)
	tilt up

dev-ci: ## Exécute la boucle Tilt en mode CI (build, déploiement, attente de readiness)
	tilt ci --timeout 15m
