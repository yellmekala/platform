# ops-agent cloud image: the ops-agent image plus the ai-gateway runbook, baked in because OPSAGENT_RUNBOOK is a file
# path and Fargate cannot bind-mount. Built by infra/terraform/scripts/build-push-images.sh, which
#   1. builds and pushes the plain ops-agent image as <REGISTRY>/ops-agent:base-<SHA>, then
#   2. stages this Dockerfile + $GATEWAY_DIR/docs/RUNBOOK.md in a temporary context and builds
#      --build-arg BASE_IMAGE=<REGISTRY>/ops-agent:base-<SHA>, pushed as <REGISTRY>/ops-agent:<SHA>.
# The runbook is not copied into this repo: the ai-gateway repo owns it.
ARG BASE_IMAGE
FROM ${BASE_IMAGE}
COPY RUNBOOK.md /app/runbook/RUNBOOK.md
