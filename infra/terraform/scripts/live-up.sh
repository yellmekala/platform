#!/usr/bin/env bash
# D4 manual window: start a live session. Starts RDS (if stopped), then Redis + Keycloak, waits for them, then the apps.
# Costs money while it runs (about USD 0.34/hour, see infra/terraform/README.md). Always finish with live-down.sh.
#   infra/terraform/scripts/live-up.sh               # every service to 1 task
#   SKIP="eka-worker prometheus" live-up.sh          # leave some services at 0
#   COUNT=1 CLUSTER=platform DB_ID=platform-pg ...   # defaults match the Terraform names
set -euo pipefail
. "$(dirname "$0")/_common.sh"

COUNT=${COUNT:-1}
SKIP=${SKIP:-}
require_session

skipped() { [[ " $SKIP " == *" $1 "* ]]; }

echo "== RDS $DB_ID"
st=$(db_status)
case "$st" in
  stopped)   awsx rds start-db-instance --db-instance-identifier "$DB_ID" --query 'DBInstance.DBInstanceStatus' --output text ;;
  available) echo "already available" ;;
  starting)  echo "already starting" ;;
  absent)    echo "RDS $DB_ID not found: apply infra/terraform/live first" >&2; exit 1 ;;
  *)         echo "RDS is '$st'; waiting" ;;
esac
echo "waiting for RDS to be available (up to about 10 minutes)..."
awsx rds wait db-instance-available --db-instance-identifier "$DB_ID"

present=$(existing_services)
up_tier() {
  local started=()
  for s in "$@"; do
    if skipped "$s"; then echo "skip $s"; continue; fi
    if ! grep -qx "$s" <<<"$present"; then echo "not in cluster: $s"; continue; fi
    scale "$s" "$COUNT"
    started+=("$s")
  done
  if [ ${#started[@]} -gt 0 ]; then
    echo "waiting for ${started[*]} to be stable..."
    awsx ecs wait services-stable --cluster "$CLUSTER" --services "${started[@]}" \
      || echo "WARN: not stable yet; check: scripts/live-status.sh and aws logs tail /ecs/$CLUSTER-<service>"
  fi
}

echo "== tier 1: ${TIER1_SERVICES[*]}"
up_tier "${TIER1_SERVICES[@]}"
echo "== tier 2: ${TIER2_SERVICES[*]}"
up_tier "${TIER2_SERVICES[@]}"

echo "== done. Status:"
"$(dirname "$0")/live-status.sh"
echo "Remember: run scripts/live-down.sh when the session ends."
