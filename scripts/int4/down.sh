#!/usr/bin/env bash
# INT-4 teardown: gateway stub stack, EKA edge stack (with its copied model volume), Keycloak + reconcile-ai Postgres.
# Also stops reconcile-ai and the fake embeddings server if still running (by port 8585 / 8599).
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
P=$(pwd -W 2>/dev/null || pwd)
for port in ${INT4_APP_PORT:-8585} ${INT4_APP2_PORT:-8586} ${INT4_EMB_PORT:-8599}; do
  pid=$(netstat -ano | awk -v p=":$port" '$2 ~ p"$" && /LISTEN/ {print $5}' | head -1); [ -n "$pid" ] && taskkill //F //PID "$pid" >/dev/null
done
( cd "$GATEWAY_DIR/deploy" && GATEWAY_CACHE_KEY=x docker compose -p ${INT4_PREFIX:-platform-int4}-gw -f compose.yaml -f "$P/compose/int4/gateway.override.yaml" down -v )
( cd "$EKA_DIR" && docker compose -p ${INT4_PREFIX:-platform-int4}-eka -f docker-compose.yml -f "$P/compose/int4/eka.override.yaml" --profile edge down -v )
docker compose -p ${INT4_PREFIX:-platform-int4} --env-file .env -f compose/int4/keycloak.yaml down -v
docker volume rm ${INT4_PREFIX:-platform-int4}-eka_eka-models >/dev/null 2>&1 || true
