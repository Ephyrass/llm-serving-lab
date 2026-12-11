# llm-serving-lab

Socle de plateforme LLM auto-hébergée : un modèle servi derrière une passerelle
OpenAI-compatible, avec métriques et dashboard. Tout démarre avec une commande.

**Semaine 0 / 8** d'une roadmap « AI Platform / MLOps » — l'objectif est de produire
un livrable public à chaque étape, pas de collectionner les certifications.

## Architecture

```mermaid
flowchart LR
    C[Client / curl] -->|OpenAI API<br/>127.0.0.1:4000| L[LiteLLM]
    L -->|/v1/chat/completions| M[llama.cpp<br/>Qwen3.5-2B]
    P[Prometheus] -. scrape /metrics .-> L
    P -. scrape /metrics .-> M
    G[Grafana] -->|PromQL| P
```

Un seul point d'entrée public : LiteLLM. Le serveur de modèle n'est pas exposé sur
l'hôte, ce qui permet d'y brancher plus tard vLLM, un modèle distant ou un fallback
sans changer l'API côté client.

| Composant  | Rôle                                   | Image / version                  | Port local |
| ---------- | -------------------------------------- | -------------------------------- | ---------- |
| llama.cpp  | Inférence OpenAI-compatible            | `ghcr.io/ggml-org/llama.cpp:server` | interne 8080 |
| LiteLLM    | Gateway : clés, quotas, fallback, métriques | `ghcr.io/berriai/litellm:main-latest` | 4000 |
| Prometheus | Collecte des métriques                 | `prom/prometheus:v3.17.0`        | 9090       |
| Grafana    | Dashboard provisionné as code          | `grafana/grafana:13.3.3`         | 3001       |
| Qwen3.5-2B | Modèle Q4_K_M (1,28 Go)                | `unsloth/Qwen3.5-2B-GGUF`        | —          |

## Démarrage

```bash
cp .env.example .env     # optionnel : les valeurs par défaut fonctionnent
make up                  # télécharge le modèle (~1,3 Go) au premier lancement
make smoke               # traverse toute la chaîne et affiche les chiffres
```

Puis ouvrir <http://127.0.0.1:3001> → dossier **LLM Serving Lab** →
dashboard **LLM Serving Lab**.

> Le port 3000 est souvent déjà utilisé (autre Grafana, outil de dev). Surcharge
> possible avec `GRAFANA_PORT=3002` dans `.env`.

### Appel manuel

```bash
curl -s http://127.0.0.1:4000/v1/chat/completions \
  -H "Authorization: Bearer sk-local-dev-master-key" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "local-llm",
    "messages": [{"role": "user", "content": "Bonjour, qui es-tu ?"}],
    "max_tokens": 64
  }'
```

Le nom `local-llm` est volontairement stable : c'est un alias de flotte, pas le nom
du modèle. On peut changer le modèle derrière sans casser les clients.

## Premiers chiffres réels

Mesurés sur un laptop **i7-1165G7 (4 cœurs), 15 Go de RAM, sans GPU NVIDIA**,
modèle Q4_K_M, 128 tokens de sortie max, température 0, médiane sur 3 requêtes
identiques (111 tokens générés à chaque fois) :

| Métrique                           | Valeur |
| ---------------------------------- | ------ |
| Débit de génération (bout en bout) | **26,6 tok/s** |
| Latence de la requête              | **4,17 s** |
| RAM du conteneur llama.cpp         | **~0,9 Go** |

La mesure complète est reproductible avec `make smoke` ; les 3 runs sont lancés
avec le même prompt et le même seed. Le débit « côté llama.cpp » (génération pure,
hors réseau et gateway) est de 27,0 tok/s : l'écart de débit entre le client et le
moteur reste donc inférieur à 2 % sur ce scénario local.

Ces chiffres sont volontairement modestes : ils décrivent une machine de développeur,
pas un GPU de datacenter. Le but est qu'ils soient **reproductibles** avec la même
commande.

## Choix techniques

### Pourquoi llama.cpp et pas vLLM ici ?

La machine de développement n'a **pas de GPU NVIDIA** (iGPU Intel Iris Xe), donc vLLM
n'est pas exécutable localement. llama.cpp sert la même API OpenAI-compatible, ce qui
permet de valider toute la chaîne (gateway, métriques, dashboard) sans GPU. Sur une
machine NVIDIA, seul le service `llama` est à remplacer par vLLM : le reste de la
stack ne bouge pas.

### Pourquoi Qwen3.5-2B ?

Qwen 4 est sorti le 4 décembre 2026, mais son seul modèle open-weight est
**Qwen4-35B-A3B** (~37 Go en Q4), hors budget pour 15 Go de RAM. Les petits Qwen 4
sont annoncés, sans date. Qwen3.5-2B (mars 2026) tient dans **1,28 Go** en Q4_K_M,
parle français, et fonctionne en mode non-thinking par défaut — parfait pour un CPU.

| Modèle          | Q4_K_M  | Positionnement                          |
| --------------- | ------- | --------------------------------------- |
| Qwen3.5-0.8B    | ~0,5 Go | débit maximal, qualité moindre          |
| **Qwen3.5-2B**  | **1,28 Go** | **défaut : meilleur compromis CPU**  |
| Qwen3.5-4B      | ~3,0 Go | meilleure qualité, ~2× plus lent        |
| Qwen4-35B-A3B   | ~37 Go  | hors budget RAM                         |

Pour changer de modèle : modifier `MODEL_URL` / `MODEL_FILE` dans `compose.yaml`,
le nom dans `litellm/config.yaml`, puis `docker compose up -d --force-recreate`.

### Pourquoi LiteLLM devant le modèle ?

- une seule API à exposer, plusieurs modèles potentiels derrière ;
- clés virtuelles par équipe, quotas et budgets (semaine 1) ;
- fallback et retries sans toucher au client ;
- métriques Prometheus normalisées (`litellm_*`) en plus de celles de llama.cpp.

## Structure

```text
.
├── compose.yaml
├── Makefile
├── litellm/config.yaml          # modèle + callbacks Prometheus
├── prometheus/prometheus.yml    # scrape LiteLLM + llama.cpp
├── grafana/
│   ├── dashboards/llm-serving.json
│   └── provisioning/            # datasource + dashboard as code
├── scripts/smoke-test.sh        # test de bout en bout
├── models/                      # GGUF téléchargé (gitignored)
└── .env.example
```

## Sécurité

Tous les ports sont liés à `127.0.0.1`. La clé maître et le mot de passe Grafana
par défaut sont des valeurs de **développement local** : à remplacer dans `.env`
avant tout déploiement, et à ne jamais committer.

## Suite (semaine 1)

- [ ] Clés virtuelles LiteLLM par équipe + budgets
- [ ] Test de charge `k6` / `locust` à 1, 4, 16 utilisateurs
- [ ] `bench.md` : tokens/s, p50/p95, taux d'erreur, RAM
- [ ] Identifier ce qui sature en premier (CPU, mémoire, file d'attente)
