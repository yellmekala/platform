# No secret values are output. Secret ARNs and names are not secret.

output "alb_dns_name" {
  description = "ALB DNS name: the target of every Porkbun record."
  value       = aws_lb.main.dns_name
}

output "acm_validation_records" {
  description = "Add these at Porkbun (type CNAME) so ACM can issue the certificate. Porkbun's host field wants the name WITHOUT the trailing .<domain>."
  value       = local.acm_validation_records
}

output "porkbun_dns_records" {
  description = "Records the owner creates at Porkbun. Apex: ALIAS (Porkbun's CNAME-flattening record) to the ALB."
  value = concat(
    [{ type = "ALIAS", host = "", answer = aws_lb.main.dns_name, note = "apex ${var.domain} (landing page)" }],
    [for k, h in local.hosts : { type = "CNAME", host = k, answer = aws_lb.main.dns_name, note = h }],
  )
}

output "public_urls" {
  description = "Public URLs once DNS and the certificate are in place."
  value       = { for k, h in local.hosts : k => "https://${h}" }
}

output "oidc_issuer" {
  description = "Issuer every service validates (must match Keycloak's KC_HOSTNAME exactly)."
  value       = local.oidc_issuer
}

output "ecr_repository_urls" {
  description = "Push targets (build for linux/arm64)."
  value       = { for k, r in aws_ecr_repository.this : k => r.repository_url }
}

output "ecs_cluster_name" {
  description = "Cluster used by scripts/live-*.sh."
  value       = aws_ecs_cluster.main.name
}

output "ecs_service_names" {
  description = "Every ECS service in the cluster."
  value = [
    module.keycloak.service_name, module.redis.service_name, module.gateway.service_name,
    module.eka_core.service_name, module.eka_worker.service_name, module.eka_edge.service_name,
    module.reconcile.service_name, module.ops_agent.service_name, module.prometheus.service_name,
    module.alertmanager.service_name,
  ]
}

output "rds_identifier" {
  description = "RDS instance id used by scripts/live-*.sh."
  value       = aws_db_instance.main.identifier
}

output "rds_address" {
  description = "Private RDS endpoint (reachable only from the tasks SG)."
  value       = aws_db_instance.main.address
}

output "secret_names" {
  description = "Secrets Manager names (values are never output). Put the OpenAI key into reconcile-openai by CLI."
  value       = concat([for s in aws_secretsmanager_secret.service : s.name], [aws_secretsmanager_secret.reconcile_openai.name])
}

output "anchor_bucket_name" {
  description = "reconcile-ai audit anchor bucket (Object Lock GOVERNANCE, 1 day), or null."
  value       = one(aws_s3_bucket.anchors[*].bucket)
}

output "eka_files_bucket_name" {
  description = "EKA document files bucket."
  value       = aws_s3_bucket.eka_files.bucket
}

output "db_bootstrap_run_task_command" {
  description = "Run once after the first apply (RDS must be available)."
  value = join(" ", [
    "aws ecs run-task --profile portfolio --region ${var.region}",
    "--cluster ${aws_ecs_cluster.main.name} --launch-type FARGATE",
    "--task-definition ${aws_ecs_task_definition.db_bootstrap.family}",
    "--network-configuration 'awsvpcConfiguration={subnets=[${aws_subnet.public[0].id}],securityGroups=[${aws_security_group.tasks.id}],assignPublicIp=ENABLED}'",
  ])
}

output "eka_migrate_run_task_command" {
  description = "Run EKA's Alembic migrations once (after db bootstrap, before scaling EKA up)."
  value = join(" ", [
    "aws ecs run-task --profile portfolio --region ${var.region}",
    "--cluster ${aws_ecs_cluster.main.name} --launch-type FARGATE",
    "--task-definition ${module.eka_core.task_definition_family}",
    "--network-configuration 'awsvpcConfiguration={subnets=[${aws_subnet.public[0].id}],securityGroups=[${aws_security_group.tasks.id}],assignPublicIp=ENABLED}'",
    "--overrides '{\"containerOverrides\":[{\"name\":\"eka-core\",\"command\":[\"alembic\",\"upgrade\",\"head\"]}]}'",
  ])
}

# Invariants surfaced for tests and reviews.
output "invariants" {
  description = "Key cost/safety settings in one place."
  value = {
    region                = var.region
    alb_idle_timeout      = aws_lb.main.idle_timeout
    rds_engine_version    = aws_db_instance.main.engine_version
    rds_instance_class    = aws_db_instance.main.instance_class
    rds_multi_az          = aws_db_instance.main.multi_az
    landing_body_chars    = length(local.landing_html)
    acm_dns_validated     = var.acm_dns_validated
    secret_recovery_days  = distinct(concat([for s in aws_secretsmanager_secret.service : s.recovery_window_in_days], [aws_secretsmanager_secret.reconcile_openai.recovery_window_in_days]))
    default_route_targets = aws_route.public_internet.gateway_id
  }
}
