#!/usr/bin/env bash
# INT-4: start reconcile-ai (mock-llm profile, gateway route + EKA knowledge on) against the INT-4 stack.
# Usage: start_app.sh <jar> <log> <port> [extra env as NAME=VALUE ...]
# No paid call is possible: embeddings go to the local stand-in (fake_embeddings.py, port 8599) with a dummy key, and the
# only chat path is the ai-gateway stub provider. Run from the platform repo root; reads .env (secrets never printed).
set -euo pipefail
JAR=$1; LOG=$2; PORT=$3; shift 3
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
KC_PORT=${INT4_KC_PORT:-8590}; GW_PORT=${INT4_GW_PORT:-8580}; EKA_PORT=${INT4_EKA_PORT:-8680}; DBP=${INT4_DB_PORT:-5633}; EMB=${INT4_EMB_PORT:-8599}
# REAL_OPENAI=1 (INT-4b step 6 only) keeps the OPENAI_API_KEY from .env for the embeddings; otherwise a dummy key and the local stand-in
if [ "${REAL_OPENAI:-0}" != 1 ]; then export OPENAI_API_KEY=dummy-not-a-real-key SPRING_AI_OPENAI_BASE_URL=http://localhost:$EMB; else unset SPRING_AI_OPENAI_BASE_URL; fi
ISSUER=http://localhost:$KC_PORT/realms/platform
export SPRING_APPLICATION_JSON='{"reconcile":{
  "gateway":{"tenants":{
    "[tenant-a]":{"client-id":"svc-reconcile-tenant-a","client-secret-env":"KC_SVC_TENANT_A_SECRET"},
    "[tenant-b]":{"client-id":"svc-reconcile-tenant-b","client-secret-env":"KC_SVC_TENANT_B_SECRET"}}},
  "knowledge":{"tenants":{
    "[tenant-a]":{"client-id":"svc-reconcile-tenant-a","client-secret-env":"KC_SVC_TENANT_A_SECRET"},
    "[tenant-b]":{"client-id":"svc-reconcile-tenant-b","client-secret-env":"KC_SVC_TENANT_B_SECRET"}}}}}'
for kv in "$@"; do export "$kv"; done
SERVER_PORT=$PORT SPRING_PROFILES_ACTIVE=mock-llm DB_URL=jdbc:postgresql://localhost:$DBP/reconcile \
DB_USER=reconcile DB_PASSWORD=reconcile DB_APP_USER=reconcile_app DB_APP_PASSWORD=reconcile_app \
GATEWAY_ENABLED=true GATEWAY_BASE_URL=http://localhost:$GW_PORT \
GATEWAY_TOKEN_URI=$ISSUER/protocol/openid-connect/token GATEWAY_TOKEN_SCOPE=aud-ai-gateway \
KNOWLEDGE_ENABLED=true EKA_BASE_URL=http://localhost:$EKA_PORT \
KNOWLEDGE_TOKEN_URI=$ISSUER/protocol/openid-connect/token \
nohup "C:/Program Files/Java/jdk-21/bin/java" -jar "$JAR" > "$LOG" 2>&1 &
echo $! > "$LOG.pid"
for _ in $(seq 1 90); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$PORT/actuator/health")" = 200 ] && { echo "up on $PORT"; exit 0; }; sleep 2
done
echo "did not start; see $LOG"; exit 1
