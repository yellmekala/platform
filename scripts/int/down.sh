#!/usr/bin/env bash
# Stop and remove the INT-2 / INT-3 stack and its volumes (synthetic data only).
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
PLATFORM_DIR=$(pwd -W 2>/dev/null || pwd)
( cd "$EKA_DIR" && docker compose -p platform-int-eka -f docker-compose.yml -f "$PLATFORM_DIR/compose/int/eka.override.yaml" --profile edge down -v ) 2>/dev/null
( cd "$GATEWAY_DIR/deploy" && GATEWAY_CACHE_KEY=x docker compose -p platform-int-gw down -v )
docker compose --env-file .env -f compose/int/compose.yaml down -v
