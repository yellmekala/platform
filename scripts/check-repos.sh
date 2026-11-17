#!/usr/bin/env bash
# Read-only check: each service repo path from .env exists, has PLATFORM_FACTS.md,
# and reports its branch, HEAD commit, unpushed/unpulled commits, uncommitted files and
# whether the facts file is committed and clean. The platform repo itself is listed first.
# Usage: scripts/check-repos.sh [path/to/.env]
set -euo pipefail

ENV_FILE="${1:-.env}"
[ -f "$ENV_FILE" ] || { echo "missing $ENV_FILE (copy .env.example)"; exit 2; }
set -a
# shellcheck source=/dev/null
. "$ENV_FILE"
set +a

status=0
PLATFORM_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
b=$(git -C "$PLATFORM_DIR" rev-parse --abbrev-ref HEAD)
sync=$(git -C "$PLATFORM_DIR" rev-list --left-right --count "@{u}...HEAD" 2>/dev/null | awk '{print "behind="$1" ahead="$2}' || echo "no-upstream")
echo "OK   PLATFORM_DIR branch=$b head=$(git -C "$PLATFORM_DIR" rev-parse --short HEAD) $sync dirty_files=$(git -C "$PLATFORM_DIR" status --porcelain | wc -l | tr -d ' ')"
for var in RECONCILE_AI_DIR EKA_DIR GATEWAY_DIR OPS_AGENT_DIR; do
  if [ "$var" = OPS_AGENT_DIR ] && [ -z "${OPS_AGENT_DIR:-}" ]; then continue; fi  # optional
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
  branch=$(git -C "$dir" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "?")
  sync=$(git -C "$dir" rev-list --left-right --count "@{u}...HEAD" 2>/dev/null | awk '{print "behind="$1" ahead="$2}' || echo "no-upstream")
  echo "OK   $var branch=$branch head=$head $sync dirty_files=$dirty facts=$facts"
  [ "${facts%%@*}" = "committed" ] || status=1
done
exit $status
