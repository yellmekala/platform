#!/usr/bin/env bash
# Shared settings for live-up.sh, live-down.sh, live-status.sh and build-push-images.sh. Sourced, not run.
# Needs AWS CLI v2.32+ and a session from `aws login --profile portfolio` (12 h).
set -euo pipefail

AWS_PROFILE_NAME=${AWS_PROFILE_NAME:-portfolio}
AWS_REGION_NAME=ap-southeast-2 # the only region the RegionFloor SCP allows
CLUSTER=${CLUSTER:-platform}
DB_ID=${DB_ID:-platform-pg}

# Start order: data + identity first (everything else needs Postgres, Redis and the issuer), then the apps.
TIER1_SERVICES=(redis keycloak)
TIER2_SERVICES=(gateway eka-edge eka-core eka-worker reconcile ops-agent prometheus alertmanager)

awsx() { aws --profile "$AWS_PROFILE_NAME" --region "$AWS_REGION_NAME" "$@"; }

require_session() {
  # Prints nothing about the account; only fails when there is no valid session.
  if ! awsx sts get-caller-identity --query 'Arn' --output text >/dev/null 2>&1; then
    echo "No valid AWS session. Run: aws login --profile $AWS_PROFILE_NAME" >&2
    exit 1
  fi
}

db_status() {
  awsx rds describe-db-instances --db-instance-identifier "$DB_ID" \
    --query 'DBInstances[0].DBInstanceStatus' --output text 2>/dev/null || echo "absent"
}

existing_services() {
  awsx ecs list-services --cluster "$CLUSTER" --query 'serviceArns[]' --output text 2>/dev/null \
    | tr '\t' '\n' | sed 's#.*/##' | sed '/^$/d'
}

scale() { # scale <service> <count>
  awsx ecs update-service --cluster "$CLUSTER" --service "$1" --desired-count "$2" \
    --query 'service.[serviceName,desiredCount]' --output text
}
