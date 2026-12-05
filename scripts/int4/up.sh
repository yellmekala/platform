#!/usr/bin/env bash
# INT-4 / INT-4b: bring up Keycloak (platform realm) + reconcile-ai Postgres, the ai-gateway stub stack and the EKA edge stack.
# Usage (from the platform repo root):  set -a; . scripts/int4/env-b.sh; set +a; bash scripts/int4/up.sh
# Without env-b.sh it uses the INT-4 names and ports. Secrets come from the git-ignored .env and are never printed.
# An EKA model volume copied from an existing local stack (EKA_MODELS_SRC, default platform-eka_eka-models) avoids a
# 200 MB model download. Extra gateway compose file (e.g. a real-provider override) via GATEWAY_EXTRA_COMPOSE.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
P=$(pwd -W 2>/dev/null || pwd)
PFX=${INT4_PREFIX:-platform-int4}
KC_PORT=${INT4_KC_PORT:-8590}
docker compose -p "$PFX" --env-file .env -f compose/int4/keycloak.yaml up -d --wait --wait-timeout 240
GW_EXTRA=()
[ -n "${GATEWAY_EXTRA_COMPOSE:-}" ] && GW_EXTRA=(-f "$GATEWAY_EXTRA_COMPOSE")
( cd "$GATEWAY_DIR/deploy" && GATEWAY_CACHE_KEY=$(openssl rand -base64 32 | tr "/+" "Ab") docker compose -p "$PFX-gw" \
  -f compose.yaml -f "$P/compose/int4/gateway.override.yaml" "${GW_EXTRA[@]}" up -d --wait --wait-timeout 240 )
SRC=${EKA_MODELS_SRC:-platform-eka_eka-models}
if ! docker volume inspect "$PFX-eka_eka-models" >/dev/null 2>&1; then
  docker volume create "$PFX-eka_eka-models" >/dev/null
  docker run --rm -v "$SRC":/from:ro -v "$PFX-eka_eka-models":/to pgvector/pgvector:pg16 sh -c 'cp -a /from/. /to/'
fi
( cd "$EKA_DIR" && EKA_EDGE_OIDC_ISSUER=http://localhost:$KC_PORT/realms/platform \
  EKA_EDGE_OIDC_JWK_SET_URI=http://host.docker.internal:$KC_PORT/realms/platform/protocol/openid-connect/certs \
  docker compose -p "$PFX-eka" -f docker-compose.yml -f "$P/compose/int4/eka.override.yaml" --profile edge up -d --build --wait --wait-timeout 300 )
echo "stack up: keycloak $KC_PORT, gateway ${INT4_GW_PORT:-8580}, eka edge ${INT4_EKA_PORT:-8680}, reconcile db ${INT4_DB_PORT:-5633}"
