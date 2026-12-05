#!/usr/bin/env bash
# Read-only: RDS state, desired/running count per ECS service, target health per ALB target group, ALB DNS name.
set -euo pipefail
. "$(dirname "$0")/_common.sh"
require_session

echo "== RDS $DB_ID: $(db_status)"

echo "== ECS services in $CLUSTER (name desired running pending)"
mapfile -t services < <(existing_services)
if [ ${#services[@]} -gt 0 ]; then
  # describe-services accepts at most 10 names per call.
  for ((i = 0; i < ${#services[@]}; i += 10)); do
    awsx ecs describe-services --cluster "$CLUSTER" --services "${services[@]:i:10}" \
      --query 'services[].[serviceName,desiredCount,runningCount,pendingCount]' --output text
  done | sort
else
  echo "no services"
fi

echo "== Target health"
for tg in $(awsx elbv2 describe-target-groups --query "TargetGroups[?starts_with(TargetGroupName, '$CLUSTER-')].TargetGroupArn" --output text 2>/dev/null); do
  name=${tg#*targetgroup/}; name=${name%%/*}
  states=$(awsx elbv2 describe-target-health --target-group-arn "$tg" --query 'TargetHealthDescriptions[].TargetHealth.State' --output text)
  echo "$name: ${states:-no targets}"
done

echo "== ALB"
awsx elbv2 describe-load-balancers --names "$CLUSTER-alb" --query 'LoadBalancers[0].[DNSName,State.Code]' --output text 2>/dev/null || echo "absent"
