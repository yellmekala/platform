#!/usr/bin/env bash
# Start the Q0 spike stacks: platform Keycloak (8190), ai-gateway on the platform realm (8280),
# EKA edge + core on the platform realm (8080). Run from the platform repo root with .env filled in.
# Nothing in the service repos is edited: overrides come from compose/spikes/ and shell variables.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a

PLATFORM_DIR=$(pwd -W 2>/dev/null || pwd)
ISSUER=http://localhost:8190/realms/platform
JWKS=http://host.docker.internal:8190/realms/platform/protocol/openid-connect/certs

echo "== Keycloak"
docker compose --env-file .env -f compose/spikes/keycloak.yaml up -d
for _ in $(seq 1 60); do
  curl -fs "$ISSUER/.well-known/openid-configuration" >/dev/null && break; sleep 3
done

echo "== ai-gateway (stub provider, JWKS mode, port 8280)"
( cd "$GATEWAY_DIR/deploy" && GATEWAY_PORT=8280 GATEWAY_CACHE_KEY=$(openssl rand -base64 32 | tr "/+" "Ab") \
  docker compose -p platform-gw -f compose.yaml -f "$PLATFORM_DIR/compose/spikes/gateway.override.yaml" up -d --wait )

echo "== EKA edge profile (issuer = platform realm, port 8080)"
( cd "$EKA_DIR" && EKA_EDGE_OIDC_ISSUER=$ISSUER EKA_EDGE_OIDC_JWK_SET_URI=$JWKS \
  docker compose -p platform-eka --profile edge up -d --build )
for _ in $(seq 1 60); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/api/v1/me)" = 401 ] && break; sleep 3
done
echo "ready: keycloak 8190, gateway 8280, eka edge 8080"
