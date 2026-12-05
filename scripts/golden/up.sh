#!/usr/bin/env bash
# Q4.2 golden path stack (PAID: the gateway calls OpenAI; approve before running).
#   platform Keycloak  :8190   realm "platform", clients svc-reconcile-tenant-a/b
#   EKA edge + core    :8080   issuer = platform realm (as spike S-2)
#   ai-gateway         :8280   real-provider profile (gpt-4o-mini), default tenant ceiling 0.50 USD
#   reconcile-ai       :8085   KNOWLEDGE_ENABLED + GATEWAY_ENABLED, per-tenant clients for both, mock-llm profile so
#                              no direct chat model exists: the only chat path is the gateway
# reconcile-ai still embeds evidence with OpenAI embeddings (its default), so it gets OPENAI_API_KEY for that only.
# Run from the platform repo root with .env filled in (KC_* secrets, OPENAI_API_KEY). Nothing is printed from .env.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
: "${OPENAI_API_KEY:?add OPENAI_API_KEY to the platform .env (git-ignored)}"

PLATFORM_DIR=$(pwd -W 2>/dev/null || pwd)
ISSUER=http://localhost:8190/realms/platform
JWKS=http://host.docker.internal:8190/realms/platform/protocol/openid-connect/certs
APP_PORT=${APP_PORT:-8085}
LOG_DIR=.golden; mkdir -p "$LOG_DIR"

echo "== Keycloak"
docker compose --env-file .env -f compose/spikes/keycloak.yaml up -d
for _ in $(seq 1 60); do curl -fs "$ISSUER/.well-known/openid-configuration" >/dev/null && break; sleep 3; done

echo "== ai-gateway (REAL provider, port 8280)"
( cd "$GATEWAY_DIR/deploy" && GATEWAY_PORT=8280 GATEWAY_CACHE_KEY=$(openssl rand -base64 32 | tr "/+" "Ab") \
  docker compose -p platform-gw -f compose.yaml -f "$PLATFORM_DIR/compose/spikes/gateway.override.yaml" \
    -f "$PLATFORM_DIR/compose/golden/gateway.live.yaml" up -d --wait )

echo "== EKA edge (port 8080)"
( cd "$EKA_DIR" && EKA_EDGE_OIDC_ISSUER=$ISSUER EKA_EDGE_OIDC_JWK_SET_URI=$JWKS \
  docker compose -p platform-eka --profile edge up -d --build )
for _ in $(seq 1 80); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/api/v1/me)" = 401 ] && break; sleep 3
done

echo "== reconcile-ai Postgres + Redis"
( cd "$RECONCILE_AI_DIR" && docker compose -f docker/docker-compose.yml \
  -f "$PLATFORM_DIR/compose/golden/reconcile-db.override.yaml" up -d --wait postgres redis )

echo "== reconcile-ai app on :$APP_PORT"
JAR=$(ls "$RECONCILE_AI_DIR"/target/reconcile-ai-*.jar 2>/dev/null | grep -v plain | head -1 || true)
if [ -z "$JAR" ]; then
  ( cd "$RECONCILE_AI_DIR" && mvn -q -B package -DskipTests ) && \
  JAR=$(ls "$RECONCILE_AI_DIR"/target/reconcile-ai-*.jar | grep -v plain | head -1)
fi
cp "$JAR" "$LOG_DIR/reconcile-ai.jar"   # run a copy, so a rebuild in reconcile-ai is never blocked by a locked jar
# Map keys with brackets keep the exact tenant id; secrets are referenced by variable name only.
SPRING_APPLICATION_JSON=$(cat <<'JSON'
{"reconcile":{
  "gateway":{"tenants":{
    "[tenant-a]":{"client-id":"svc-reconcile-tenant-a","client-secret-env":"KC_SVC_TENANT_A_SECRET"},
    "[tenant-b]":{"client-id":"svc-reconcile-tenant-b","client-secret-env":"KC_SVC_TENANT_B_SECRET"}}},
  "knowledge":{"tenants":{
    "[tenant-a]":{"client-id":"svc-reconcile-tenant-a","client-secret-env":"KC_SVC_TENANT_A_SECRET"},
    "[tenant-b]":{"client-id":"svc-reconcile-tenant-b","client-secret-env":"KC_SVC_TENANT_B_SECRET"}}}}}
JSON
)
export SPRING_APPLICATION_JSON
# Local throwaway credentials from reconcile-ai's docker-compose.yml, set explicitly so an empty DB_* variable in the
# caller's shell cannot override the app defaults.
SERVER_PORT=$APP_PORT SPRING_PROFILES_ACTIVE=mock-llm DB_URL=jdbc:postgresql://localhost:5433/reconcile \
DB_USER=reconcile DB_PASSWORD=reconcile DB_APP_USER=reconcile_app DB_APP_PASSWORD=reconcile_app \
GATEWAY_ENABLED=true GATEWAY_BASE_URL=http://localhost:8280 \
GATEWAY_TOKEN_URI=$ISSUER/protocol/openid-connect/token GATEWAY_TOKEN_SCOPE=aud-ai-gateway \
KNOWLEDGE_ENABLED=true EKA_BASE_URL=http://localhost:8080 \
KNOWLEDGE_TOKEN_URI=$ISSUER/protocol/openid-connect/token KNOWLEDGE_FAIL_CLOSED=${KNOWLEDGE_FAIL_CLOSED:-false} \
nohup java -jar "$LOG_DIR/reconcile-ai.jar" > "$LOG_DIR/reconcile-ai.log" 2>&1 &
echo $! > "$LOG_DIR/reconcile-ai.pid"
for _ in $(seq 1 90); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$APP_PORT/actuator/health")" = 200 ] && break; sleep 2
done
curl -fs "http://localhost:$APP_PORT/actuator/health" >/dev/null || { echo "reconcile-ai did not start; see $LOG_DIR/reconcile-ai.log"; exit 1; }
echo "ready: keycloak 8190, eka 8080, gateway 8280 (real provider), reconcile-ai $APP_PORT"
