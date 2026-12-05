#!/usr/bin/env bash
# FREE golden path stack (no paid call): the INT-4b stack (own ports and project names, fresh volumes) with the gateway on
# its real-provider profile pointed at the local OpenAI stand-in (compose/golden/openai-mock.py, a sidecar), and
# reconcile-ai on the mock-llm profile with the gateway route and EKA knowledge on. Then:
#   GOLDEN_KC_PORT=8790 GOLDEN_EKA_PORT=8880 GOLDEN_GW_PORT=8780 GOLDEN_EKA_EDGE_CONTAINER=platform-int4b-eka-edge-1 \
#     powershell -ExecutionPolicy Bypass -File scripts/golden/golden-path.ps1 -BaseUrl http://localhost:8785 [-EkaDown]
# Teardown: bash scripts/golden/local-free-down.sh. Run from the platform repo root; secrets come from .env, never printed.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . scripts/int4/env-b.sh; set +a
P=$(pwd -W 2>/dev/null || pwd)
mkdir -p .golden
export PLATFORM_DIR=$P
GATEWAY_EXTRA_COMPOSE="$P/compose/golden/gateway.mock-openai.yaml" bash scripts/int4/up.sh
nohup python scripts/int4/fake_embeddings.py "$INT4_EMB_PORT" > .golden/emb.log 2>&1 &
echo $! > .golden/emb.pid
set -a; . ./.env; set +a; JAR=$(ls "$RECONCILE_AI_DIR"/target/reconcile-ai-*.jar | grep -v plain | head -1)
cp "$JAR" .golden/reconcile-ai.jar
bash scripts/int4/start_app.sh .golden/reconcile-ai.jar .golden/app.log "$INT4_APP_PORT" "$@"
