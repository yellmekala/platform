#!/usr/bin/env bash
# D4 manual window: end a live session. Scales EVERY service in the cluster to 0, then stops RDS.
# What keeps billing afterwards (about USD 0.045/hour, roughly USD 32/month): the ALB and its two public IPv4
# addresses, secrets, RDS storage, EFS, ECR images, the Cloud Map zone. Idle for more than about two days: destroy.
# Note: AWS restarts a stopped RDS instance automatically after 7 days. Run this again (or destroy) before then.
set -euo pipefail
. "$(dirname "$0")/_common.sh"
require_session

echo "== ECS services in $CLUSTER -> 0"
mapfile -t services < <(existing_services)
if [ ${#services[@]} -eq 0 ]; then
  echo "no services (cluster absent or empty)"
else
  for s in "${services[@]}"; do scale "$s" 0; done
  echo "waiting for tasks to stop..."
  awsx ecs wait services-stable --cluster "$CLUSTER" --services "${services[@]}" || echo "WARN: some tasks still stopping"
fi

echo "== RDS $DB_ID"
st=$(db_status)
case "$st" in
  available) awsx rds stop-db-instance --db-instance-identifier "$DB_ID" --query 'DBInstance.DBInstanceStatus' --output text
             echo "stopping; AWS restarts it automatically after 7 days" ;;
  stopped|stopping) echo "already $st" ;;
  absent) echo "not found" ;;
  *) echo "RDS is '$st'; cannot stop now. Re-run this script in a few minutes." >&2; exit 1 ;;
esac

echo "== done. Running tasks:"
awsx ecs list-tasks --cluster "$CLUSTER" --desired-status RUNNING --query 'length(taskArns)' --output text 2>/dev/null || true
