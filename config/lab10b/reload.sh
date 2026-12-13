#!/usr/bin/env bash
# Valide agent/config.yaml dans un conteneur jetable, puis redemarre l'agent
# seulement si la configuration est valide.
set -euo pipefail
cd "$(dirname "$0")"

if ! docker compose run --rm --no-deps -T agent validate --config=/etc/otelcol/config.yaml; then
  echo "Configuration invalide : l'agent conserve sa configuration en cours." >&2
  exit 1
fi

docker compose restart agent >/dev/null
sleep 2
docker compose ps agent --format "{{.Name}} : {{.Status}}"
