#!/usr/bin/env bash
# Build every image for linux/arm64 and push it to ECR with one tag (default: the platform repo's short git sha).
# Needs Docker buildx, a session (aws login --profile portfolio), the ECR repos from `terraform apply`, and the repo
# paths below (same variable names as the platform .env used by scripts/int and scripts/golden):
#   RECONCILE_AI_DIR GATEWAY_DIR EKA_DIR OPS_AGENT_DIR
# Usage: TAG=abc1234 infra/terraform/scripts/build-push-images.sh [--local] [image ...]   (no args: all images)
# Pushing images to ECR costs only storage (cents). Nothing is deployed: set default_image_tag and apply, or live-up.
set -euo pipefail
LOCAL=0
if [ "${1:-}" = "--local" ]; then LOCAL=1; shift; fi # build + load only: no AWS session, no ECR login, no push
. "$(dirname "$0")/_common.sh"
[ "$LOCAL" = 1 ] || require_session

PLATFORM_DIR=$(cd "$(dirname "$0")/../../.." && pwd)
TAG=${TAG:-$(git -C "$PLATFORM_DIR" rev-parse --short HEAD 2>/dev/null || echo local)}
: "${RECONCILE_AI_DIR:?set RECONCILE_AI_DIR}" "${GATEWAY_DIR:?set GATEWAY_DIR}" "${EKA_DIR:?set EKA_DIR}" "${OPS_AGENT_DIR:?set OPS_AGENT_DIR}"

if [ "$LOCAL" = 1 ]; then
  REG=local; OUT=--load
  echo "local mode: linux/arm64 build, loaded into the local daemon, nothing pushed. tag: $TAG"
else
  ACCT=$(awsx sts get-caller-identity --query Account --output text) # used only in memory, never printed
  REG="$ACCT.dkr.ecr.$AWS_REGION_NAME.amazonaws.com"
  awsx ecr get-login-password | docker login --username AWS --password-stdin "$REG" >/dev/null
  OUT=--push
  echo "registry: <account>.dkr.ecr.$AWS_REGION_NAME.amazonaws.com  tag: $TAG"
fi

build() { # build <repo> <tag> <context> [extra buildx args...]
  local repo=$1 tag=$2 ctx=$3; shift 3
  echo "== $repo:$tag"
  docker buildx build --platform linux/arm64 -t "$REG/$repo:$tag" "$OUT" "$@" "$ctx"
}

stage() { mktemp -d "${TMPDIR:-/tmp}/platform-img.XXXXXX"; }

want() { [ $# -eq 0 ] && return 0; for w in "${SELECTED[@]}"; do [ "$w" = "$1" ] && return 0; done; return 1; }
SELECTED=("$@")
sel() { [ ${#SELECTED[@]} -eq 0 ] || want "$1"; }

# reconcile-ai: multi-stage Dockerfile builds the Angular UI and the jar itself.
sel reconcile-ai && build reconcile-ai "$TAG" "$RECONCILE_AI_DIR"

# ai-gateway: the Dockerfile copies a prebuilt exec jar; build it first.
if sel ai-gateway; then
  (cd "$GATEWAY_DIR" && ./mvnw -q -B -DskipTests package -pl gateway-api -am)
  build ai-gateway "$TAG" "$GATEWAY_DIR" -f "$GATEWAY_DIR/gateway-api/Dockerfile"
fi

# EKA core (Python) from the repo root; EKA edge (Java + Angular UI) also from the repo root with gateway/Dockerfile.
sel eka-core && build eka-core "$TAG" "$EKA_DIR"
sel eka-edge && build eka-edge "$TAG" "$EKA_DIR" -f "$EKA_DIR/gateway/Dockerfile"

# ops-agent: plain image as base-<tag>, then the cloud image with the ai-gateway runbook baked in.
if sel ops-agent; then
  (cd "$OPS_AGENT_DIR" && ./mvnw -q -B -DskipTests package)
  build ops-agent "base-$TAG" "$OPS_AGENT_DIR"
  ctx=$(stage)
  cp "$PLATFORM_DIR/ops-agent-cloud/Dockerfile" "$ctx/"
  cp "$GATEWAY_DIR/docs/RUNBOOK.md" "$ctx/"
  build ops-agent "$TAG" "$ctx" --build-arg "BASE_IMAGE=$REG/ops-agent:base-$TAG"
  rm -rf "$ctx"
fi

# Keycloak: optimized build with the cloud realm baked in.
sel keycloak && build keycloak "$TAG" "$PLATFORM_DIR/keycloak" -f "$PLATFORM_DIR/keycloak/Dockerfile.cloud"

# Prometheus: platform config + platform rules + the ai-gateway alert rules (owned by that repo).
if sel prometheus; then
  ctx=$(stage)
  cp -r "$PLATFORM_DIR/observability/cloud/prometheus/." "$ctx/"
  cp "$GATEWAY_DIR/deploy/prometheus/rules/gateway.rules.yml" "$ctx/rules/"
  build prometheus "$TAG" "$ctx"
  rm -rf "$ctx"
fi

sel alertmanager && build alertmanager "$TAG" "$PLATFORM_DIR/observability/cloud/alertmanager"

echo "done. Set default_image_tag = \"$TAG\" in live/terraform.tfvars and apply (task definitions pick up the tag)."
