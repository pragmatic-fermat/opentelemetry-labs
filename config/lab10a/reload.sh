#!/usr/bin/env bash
# Valide otelcol/config.yaml dans un conteneur jetable, puis redémarre le
# collector seulement si la configuration est valide.
set -euo pipefail
cd "$(dirname "$0")"

if ! docker compose run --rm --no-deps -T otelcol validate --config=/etc/otelcol/config.yaml; then
  echo "Configuration invalide : le collector conserve sa configuration en cours." >&2
  exit 1
fi

docker compose restart otelcol >/dev/null
sleep 2
docker compose ps otelcol --format "{{.Name}} : {{.Status}}"
