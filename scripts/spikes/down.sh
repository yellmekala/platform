#!/usr/bin/env bash
# Stop and remove the Q0 spike stacks and their volumes (synthetic data only).
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
set -a; . ./.env; set +a
( cd "$EKA_DIR" && docker compose -p platform-eka --profile edge down -v )
( cd "$GATEWAY_DIR/deploy" && GATEWAY_CACHE_KEY=x docker compose -p platform-gw down -v )
docker compose --env-file .env -f compose/spikes/keycloak.yaml down -v
