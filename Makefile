SHELL := /bin/bash
COMPOSE := docker compose

.DEFAULT_GOAL := help

.PHONY: help up down logs ps smoke urls clean

help: ## Affiche cette aide
	@echo "llm-serving-lab — commandes disponibles :"
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  make %-8s %s\n", $$1, $$2}'

up: ## Démarre la stack (télécharge le modèle au premier lancement)
	$(COMPOSE) up -d
	@echo
	@echo "Grafana    : http://127.0.0.1:3001 (admin / admin par défaut)"
	@echo "LiteLLM    : http://127.0.0.1:4000"
	@echo "Prometheus : http://127.0.0.1:9090"
	@echo
	@echo "Attendre ~30 s puis : make smoke"

down: ## Arrête la stack (conserve les données)
	$(COMPOSE) down

logs: ## Suit les logs de tous les services
	$(COMPOSE) logs -f --tail=100

ps: ## État des conteneurs
	$(COMPOSE) ps

smoke: ## Test de bout en bout + chiffres réels
	./scripts/smoke-test.sh

urls: ## Rappelle les URLs locales
	@echo "Grafana    : http://127.0.0.1:3001"
	@echo "LiteLLM    : http://127.0.0.1:4000"
	@echo "Prometheus : http://127.0.0.1:9090"

clean: ## Tout supprimer, y compris volumes (garde le modèle téléchargé)
	$(COMPOSE) down -v
