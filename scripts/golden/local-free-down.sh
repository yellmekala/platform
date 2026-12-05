#!/usr/bin/env bash
# Stops the FREE golden path stack started by local-free.sh (int4b names; images and the shared EKA model source are kept).
cd "$(dirname "$0")/../.."
set -a; . scripts/int4/env-b.sh; set +a
docker rm -f platform-int4b-gw-openai-mock-1 >/dev/null 2>&1  # sidecar from gateway.mock-openai.yaml (shares the gateway network namespace)
bash scripts/int4/down.sh
for f in .golden/emb.pid; do [ -f "$f" ] && taskkill //F //PID "$(cat $f)" >/dev/null 2>&1; rm -f "$f"; done
