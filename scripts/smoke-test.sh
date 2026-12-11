#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ -f .env ]]; then
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
fi

API="${API:-http://127.0.0.1:4000}"
KEY="${LITELLM_MASTER_KEY:-sk-local-dev-master-key}"
MODEL="${MODEL:-local-llm}"

echo "== Attente de LiteLLM =="
ready=0
for _ in $(seq 1 90); do
  if curl -fsS "$API/health/liveliness" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 2
done
if [[ "$ready" -ne 1 ]]; then
  echo "LiteLLM injoignable sur $API — lancer 'make logs'." >&2
  exit 1
fi
echo "LiteLLM est en ligne."

payload=$(cat <<JSON
{
  "model": "$MODEL",
  "messages": [
    {
      "role": "user",
      "content": "Explique en 3 phrases pourquoi un serveur d'inférence LLM doit exposer des métriques."
    }
  ],
  "max_tokens": 128,
  "temperature": 0.2,
  "stream": false
}
JSON
)

echo
echo "== Requête de bout en bout : client -> LiteLLM -> llama.cpp =="
start_ms=$(date +%s%3N)
response=""
for attempt in $(seq 1 60); do
  if response=$(curl -fsS --max-time 600 \
      "$API/v1/chat/completions" \
      -H "Authorization: Bearer $KEY" \
      -H "Content-Type: application/json" \
      -d "$payload" 2>/dev/null); then
    break
  fi
  if [[ "$attempt" -eq 60 ]]; then
    echo "Échec après 60 tentatives — le modèle n'a pas répondu." >&2
    exit 1
  fi
  if (( attempt % 10 == 0 )); then
    echo "  modèle encore en chargement (tentative $attempt/60)..."
  fi
  sleep 3
done
end_ms=$(date +%s%3N)

python3 - "$response" "$start_ms" "$end_ms" <<'PY'
import json
import sys

body = json.loads(sys.argv[1])
start_ms = int(sys.argv[2])
end_ms = int(sys.argv[3])
usage = body["usage"]
wall_s = (end_ms - start_ms) / 1000.0
content = body["choices"][0]["message"]["content"].strip()

print()
print("Réponse du modèle :")
print(content)
print()
print(f"latence bout en bout   : {wall_s:.2f} s")
print(f"tokens                 : {usage['prompt_tokens']} prompt / {usage['completion_tokens']} générés")
print(f"débit bout en bout     : {usage['completion_tokens'] / wall_s:.2f} tok/s")
timings = body.get("timings") or {}
if timings.get("predicted_per_second"):
    print(f"débit llama.cpp        : {timings['predicted_per_second']:.2f} tok/s (génération pure)")
PY

echo
echo "== Vérifications =="
if curl -fsS "http://127.0.0.1:9090/-/ready" >/dev/null 2>&1; then
  echo "Prometheus             : OK"
  value=$(curl -fsS -G \
    --data-urlencode 'query=sum(rate(llamacpp:tokens_predicted_total[1m]))' \
    "http://127.0.0.1:9090/api/v1/query" \
    | python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; print(round(float(r[0]["value"][1]), 2) if r else "n/a")')
  echo "Prometheus (1 min)     : $value tok/s"
else
  echo "Prometheus             : injoignable" >&2
fi

if curl -fsS "http://127.0.0.1:${GRAFANA_PORT:-3001}/api/health" >/dev/null 2>&1; then
  echo "Grafana                : OK -> http://127.0.0.1:${GRAFANA_PORT:-3001}"
else
  echo "Grafana                : injoignable" >&2
fi

llama_id=$(docker compose ps -q llama 2>/dev/null || true)
if [[ -n "$llama_id" ]]; then
  mem=$(docker stats --no-stream --format '{{.MemUsage}}' "$llama_id" | awk -F' / ' '{print $1}')
  echo "RAM llama.cpp          : $mem"
fi
