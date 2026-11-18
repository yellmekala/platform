#!/usr/bin/env bash
# Stops the Q4.2 golden path stack. Volumes are kept (EKA models, Postgres data); add -v to the compose calls to drop them.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
[ -f .golden/reconcile-ai.pid ] && kill "$(cat .golden/reconcile-ai.pid)" 2>/dev/null || true
rm -f .golden/reconcile-ai.pid
( cd "$GATEWAY_DIR/deploy" && GATEWAY_CACHE_KEY=x docker compose -p platform-gw -f compose.yaml down ) || true
( cd "$EKA_DIR" && docker compose -p platform-eka --profile edge down ) || true
docker compose --env-file .env -f compose/spikes/keycloak.yaml down || true
echo "golden path stack stopped (reconcile-ai Postgres/Redis left running: docker compose -f \$RECONCILE_AI_DIR/docker/docker-compose.yml stop)"
