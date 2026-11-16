#!/usr/bin/env bash
# Read-only check: each service repo path from .env exists, has PLATFORM_FACTS.md,
# and reports its HEAD commit and whether the facts file is committed and clean.
# Usage: scripts/check-repos.sh [path/to/.env]
set -euo pipefail

ENV_FILE="${1:-.env}"
[ -f "$ENV_FILE" ] || { echo "missing $ENV_FILE (copy .env.example)"; exit 2; }
set -a
# shellcheck source=/dev/null
. "$ENV_FILE"
set +a

status=0
for var in RECONCILE_AI_DIR EKA_DIR GATEWAY_DIR; do
  dir="${!var:-}"
  if [ -z "$dir" ] || [ ! -d "$dir" ]; then
    echo "FAIL $var: '$dir' is not a directory"; status=1; continue
  fi
  head=$(git -C "$dir" rev-parse --short HEAD 2>/dev/null || echo "no-git")
  if [ ! -f "$dir/PLATFORM_FACTS.md" ]; then
    facts="missing"
  elif ! git -C "$dir" ls-files --error-unmatch PLATFORM_FACTS.md >/dev/null 2>&1; then
    facts="untracked"
  elif [ -n "$(git -C "$dir" status --porcelain -- PLATFORM_FACTS.md)" ]; then
    facts="modified"
  else
    facts="committed@$(git -C "$dir" log -1 --format=%h -- PLATFORM_FACTS.md)"
  fi
  dirty=$(git -C "$dir" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
  echo "OK   $var head=$head dirty_files=$dirty facts=$facts"
  [ "${facts%%@*}" = "committed" ] || status=1
done
exit $status
