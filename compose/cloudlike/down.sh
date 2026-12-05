#!/usr/bin/env bash
# Stop the cloud-like stack. `./down.sh -v` also removes its volumes (database, logs, EKA files and model cache).
# Images are always kept. The generated .env and generated/ folder stay (both git-ignored); delete .env for fresh secrets.
set -euo pipefail
cd "$(dirname "$0")"
docker compose down --remove-orphans "$@"
