#!/usr/bin/env bash
# Start the INT-2 / INT-3 stack on its own ports: platform Keycloak 8390, ai-gateway (stub provider) 8380,
# ops-agent 8395 with three real Alertmanagers 9394-9396, EKA edge 8480 (INT_EKA=1, optional, slow first build).
# Run from the platform repo root with .env filled in (needs KC_*, GATEWAY_DIR, OPS_AGENT_DIR, EKA_DIR).
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
. scripts/int/lib.sh
PLATFORM_DIR=$(pwd -W 2>/dev/null || pwd)
C="docker compose --env-file .env -f compose/int/compose.yaml"

echo "== Keycloak (8390)"
$C up -d keycloak
for _ in $(seq 1 60); do curl -fs "$KC/.well-known/openid-configuration" >/dev/null && break; sleep 3; done

echo "== ai-gateway stub stack (8380)"
( cd "$GATEWAY_DIR/deploy" && GATEWAY_CACHE_KEY=$(openssl rand -base64 32 | tr "/+" "Ab") \
  docker compose -p platform-int-gw -f compose.yaml -f "$PLATFORM_DIR/compose/int/gateway.override.yaml" up -d --wait )

echo "== ops-agent image from the repo Dockerfile"
docker build -q -t ops-agent:int "$OPS_AGENT_DIR" >/dev/null

echo "== Alertmanager client secrets (read from the dev Keycloak, held in this shell only)"
ADM=$(admin_token)
export AM_SENDER_SECRET=$(client_secret "$ADM" ops-alertmanager-tenant-a)
export AM_VIEWER_SECRET=$(client_secret "$ADM" ops-viewer-tenant-a)

echo "== ops-agent, Mailpit, Alertmanagers"
$C up -d
for _ in $(seq 1 60); do [ "$(code $OPS/alerts)" != 000 ] && break; sleep 2; done

if [ "${INT_EKA:-0}" = 1 ]; then
  echo "== EKA edge (8480)"
  ( cd "$EKA_DIR" && EKA_EDGE_OIDC_ISSUER=$KC \
    EKA_EDGE_OIDC_JWK_SET_URI=http://host.docker.internal:8390/realms/platform/protocol/openid-connect/certs \
    docker compose -p platform-int-eka -f docker-compose.yml -f "$PLATFORM_DIR/compose/int/eka.override.yaml" --profile edge up -d --build )
  for _ in $(seq 1 60); do [ "$(code $EKA_EDGE/api/v1/me)" = 401 ] && break; sleep 3; done
fi
echo "ready: keycloak 8390, gateway 8380, ops-agent 8395, mailpit 8326"
