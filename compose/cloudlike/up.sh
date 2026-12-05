#!/usr/bin/env bash
# Start the cloud-like stack: generate secrets (.env, git-ignored), the localhost realm and the thin images, reuse or
# build the app images, then `docker compose up -d` and wait until the public URLs answer. No paid calls anywhere.
# Usage: ./up.sh [--rebuild]   (--rebuild forces a rebuild of the app images even when the local tags exist)
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"
PLATFORM="$(cd ../.. && pwd)"
GEN="$HERE/generated"
REBUILD="${1:-}"

RECONCILE_DIR="${RECONCILE_DIR:-D:/Interview_2026/AI_Projects/ReconcileAI_Project/ReconcileAI_Phase1/reconcile-ai}"
GATEWAY_DIR="${GATEWAY_DIR:-D:/Dev/ai-gateway}"
EKA_DIR="${EKA_DIR:-D:/AgenticAI_JAVA/code/docchat-rag/enterprise-knowledge-assistant}"

export IMG_RECONCILE="${IMG_RECONCILE:-reconcile-ai:local}"
export IMG_GATEWAY="${IMG_GATEWAY:-ai-gateway:console-local}"
export IMG_EKA_CORE="${IMG_EKA_CORE:-eka-core:test}"
export IMG_EKA_EDGE="${IMG_EKA_EDGE:-eka-edge:test}"
IMG_OPSAGENT_BASE="${IMG_OPSAGENT_BASE:-ops-agent:local}"

rand() { python -c "import secrets,sys;print(secrets.token_hex(int(sys.argv[1])))" "$1"; }

# ---- 1. secrets: generated once into .env (git-ignored), reused afterwards ---------------------------------------
if [ ! -f .env ]; then
  {
    echo "PG_MASTER_PASSWORD=$(rand 16)"
    for n in RECONCILE_OWNER RECONCILE_APP EKA GATEWAY KEYCLOAK OPSAGENT; do echo "DB_${n}_PW=$(rand 16)"; done
    echo "REDIS_PASSWORD=$(rand 16)"
    echo "KC_ADMIN_PASSWORD=$(rand 16)"
    echo "KC_SVC_TENANT_A_SECRET=$(rand 20)"
    echo "KC_SVC_TENANT_B_SECRET=$(rand 20)"
    echo "KC_OPS_AGENT_GATEWAY_SECRET=$(rand 20)"
    echo "OPS_WEBHOOK_TOKEN=$(rand 24)"
    echo "EKA_PSEUDONYM_SECRET=$(rand 24)"
    echo "GATEWAY_CACHE_KEY=$(python -c "import os,base64;print(base64.b64encode(os.urandom(32)).decode())")"
    echo "DEMO_USER_PASSWORD=$(rand 12)"
  } > .env
  echo "generated .env"
fi

# ---- 1b. local root CA for Caddy (kept across runs, git-ignored): known before start so the JVM that does OIDC discovery
# over the public issuer URL (reconcile-ai) can trust it, as it trusts ACM's public chain on AWS.
if [ ! -s ca/root.crt ]; then
  mkdir -p ca
  MSYS_NO_PATHCONV=1 openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650     -subj "/CN=cloudlike local root CA" -addext "basicConstraints=critical,CA:TRUE"     -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout ca/root.key -out ca/root.crt 2>/dev/null
  echo "generated local root CA"
fi

# ---- 2. generated build contexts (all under generated/, git-ignored) --------------------------------------------
rm -rf "$GEN"; mkdir -p "$GEN/truststore" "$GEN/landing" "$GEN/keycloak" "$GEN/prometheus/rules" "$GEN/alertmanager" "$GEN/ops-agent"
sed 's/attestlab\.pro/attestlab.localhost/g;s#https://\([a-z.]*attestlab.localhost\)#https://\1#g' "$PLATFORM/landing/index.html" > "$GEN/landing/index.html"
# The real realm file is never edited: the localhost variant is a substituted copy next to a copy of the Dockerfile.
sed 's/attestlab\.pro/attestlab.localhost/g' "$PLATFORM/keycloak/realm-platform.cloud.json" > "$GEN/keycloak/realm-platform.cloud.json"
cp "$PLATFORM/keycloak/Dockerfile.cloud" "$GEN/keycloak/"
cp "$PLATFORM/observability/cloud/prometheus/Dockerfile" "$PLATFORM/observability/cloud/prometheus/prometheus.yml" "$GEN/prometheus/"
cp "$PLATFORM"/observability/cloud/prometheus/rules/*.yml "$GEN/prometheus/rules/"
cp "$GATEWAY_DIR/deploy/prometheus/rules/gateway.rules.yml" "$GEN/prometheus/rules/"
cp "$PLATFORM/observability/cloud/alertmanager/"* "$GEN/alertmanager/"
cp "$PLATFORM/ops-agent-cloud/Dockerfile" "$GEN/ops-agent/"
cp "$GATEWAY_DIR/docs/RUNBOOK.md" "$GEN/ops-agent/"

# JVM truststore = the JDK's cacerts + the local root CA (mounted into reconcile-ai only).
MSYS_NO_PATHCONV=1 docker run --rm -v "$HERE/ca:/ca:ro" -v "$GEN/truststore:/out" eclipse-temurin:21-jre sh -c   'cp $JAVA_HOME/lib/security/cacerts /out/truststore.jks && keytool -importcert -noprompt -alias cloudlike-root -file /ca/root.crt -keystore /out/truststore.jks -storepass changeit >/dev/null && chmod 644 /out/truststore.jks'

# ---- 3. images --------------------------------------------------------------------------------------------------
have() { docker image inspect "$1" >/dev/null 2>&1; }
need() { [ "$REBUILD" = "--rebuild" ] || ! have "$1"; }

need "$IMG_RECONCILE" && (cd "$RECONCILE_DIR" && docker build -t "$IMG_RECONCILE" .)
if need "$IMG_GATEWAY"; then
  (cd "$GATEWAY_DIR" && ./mvnw -B -ntp -q -pl gateway-api -am package -DskipTests && docker build -f gateway-api/Dockerfile -t "$IMG_GATEWAY" .)
fi
need "$IMG_EKA_CORE" && (cd "$EKA_DIR" && docker build -t "$IMG_EKA_CORE" .)
need "$IMG_EKA_EDGE" && (cd "$EKA_DIR" && docker build -f gateway/Dockerfile -t "$IMG_EKA_EDGE" .)
have "$IMG_OPSAGENT_BASE" || { echo "build $IMG_OPSAGENT_BASE first (docker build in the ops-agent repo)"; exit 1; }

docker build -q -f "$GEN/keycloak/Dockerfile.cloud" -t cloudlike/keycloak:local "$GEN/keycloak" >/dev/null
docker build -q -t cloudlike/prometheus:local "$GEN/prometheus" >/dev/null
docker build -q -t cloudlike/alertmanager:local "$GEN/alertmanager" >/dev/null
docker build -q --build-arg BASE_IMAGE="$IMG_OPSAGENT_BASE" -t cloudlike/ops-agent:local "$GEN/ops-agent" >/dev/null

# ---- 4. start and wait ------------------------------------------------------------------------------------------
docker compose up -d
echo "waiting for the stack (first start: Keycloak realm import, EKA embedding-model download) ..."
for i in $(seq 1 120); do
  if python "$HERE/smoke.py" --wait-only >/dev/null 2>&1; then echo "stack is up"; exit 0; fi
  sleep 5
done
echo "timeout waiting for the stack; check: docker compose logs <service>"; exit 1
