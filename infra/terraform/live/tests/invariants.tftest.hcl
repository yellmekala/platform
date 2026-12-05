# Offline invariant tests: `terraform test` from infra/terraform/live (after `terraform init -backend=false`).
# The AWS provider is mocked, so nothing is created and no credentials are needed. random/tls run locally.

mock_provider "aws" {}

variables {
  aws_account_id = "123456789012" # AWS documentation example id, not a real account
}

run "defaults_hold_cost_and_safety_invariants" {
  command = plan

  # Region guard.
  assert {
    condition     = output.invariants.region == "ap-southeast-2"
    error_message = "Region must be ap-southeast-2."
  }

  # No NAT: the only default route goes to the internet gateway.
  assert {
    condition     = aws_route.public_internet.destination_cidr_block == "0.0.0.0/0" && aws_route.public_internet.nat_gateway_id == null
    error_message = "The default route must target the internet gateway, never a NAT gateway."
  }
  assert {
    condition     = length(aws_subnet.public) == 2 && alltrue([for s in aws_subnet.public : s.map_public_ip_on_launch == false])
    error_message = "Two public subnets; public IPs only for tasks that ask for one."
  }
  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway"
    error_message = "Only the free S3 gateway endpoint is allowed (no interface endpoints)."
  }

  # ALB: SSE needs a long idle timeout.
  assert {
    condition     = aws_lb.main.idle_timeout == 300
    error_message = "ALB idle_timeout must be 300 s for SSE."
  }
  assert {
    condition     = aws_lb.main.enable_deletion_protection == false && aws_lb.main.drop_invalid_header_fields == true
    error_message = "ALB must be destroyable and drop invalid headers."
  }

  # Before DNS validation: no HTTPS listener, HTTP serves the landing page as default action.
  assert {
    condition     = length(aws_lb_listener.https) == 0 && length(aws_acm_certificate_validation.main) == 0
    error_message = "HTTPS listener and certificate validation must wait for acm_dns_validated."
  }
  assert {
    condition     = aws_lb_listener.http.default_action[0].type == "fixed-response"
    error_message = "Before validation, HTTP must serve the landing page."
  }
  assert {
    condition     = output.invariants.landing_body_chars > 0 && output.invariants.landing_body_chars <= 1024
    error_message = "Landing body must be 1..1024 characters (ALB fixed-response limit)."
  }
  assert {
    condition     = aws_acm_certificate.main.domain_name == "attestlab.pro" && contains(aws_acm_certificate.main.subject_alternative_names, "*.attestlab.pro")
    error_message = "Certificate must cover the apex and the wildcard."
  }

  # RDS: PostgreSQL 17 on the cheapest class, private, single-AZ, destroyable.
  assert {
    condition     = aws_db_instance.main.engine == "postgres" && aws_db_instance.main.engine_version == "17"
    error_message = "RDS must be PostgreSQL 17."
  }
  assert {
    condition     = aws_db_instance.main.instance_class == "db.t4g.micro" && aws_db_instance.main.storage_type == "gp3" && aws_db_instance.main.allocated_storage == 20
    error_message = "RDS must be db.t4g.micro, gp3, 20 GB."
  }
  assert {
    condition     = aws_db_instance.main.publicly_accessible == false && aws_db_instance.main.multi_az == false
    error_message = "RDS must be private and single-AZ."
  }
  assert {
    condition     = aws_db_instance.main.skip_final_snapshot && !aws_db_instance.main.deletion_protection && aws_db_instance.main.backup_retention_period <= 1
    error_message = "RDS must be destroyable without a final snapshot."
  }
  assert {
    condition     = aws_db_parameter_group.pg17.family == "postgres17"
    error_message = "Parameter group family must be postgres17."
  }

  # Secrets: deleted immediately on destroy.
  assert {
    condition     = alltrue([for s in aws_secretsmanager_secret.service : s.recovery_window_in_days == 0]) && aws_secretsmanager_secret.reconcile_openai.recovery_window_in_days == 0
    error_message = "Every secret must have recovery_window_in_days = 0."
  }

  # ARM64 everywhere, public IP (no NAT), 1-day logs.
  assert {
    condition = alltrue([for a in [
      module.keycloak.cpu_architecture, module.redis.cpu_architecture, module.gateway.cpu_architecture,
      module.eka_core.cpu_architecture, module.eka_worker.cpu_architecture, module.eka_edge.cpu_architecture,
      module.reconcile.cpu_architecture, module.ops_agent.cpu_architecture, module.prometheus.cpu_architecture,
      module.alertmanager.cpu_architecture, one(aws_ecs_task_definition.db_bootstrap.runtime_platform).cpu_architecture,
    ] : a == "ARM64"])
    error_message = "Every task definition must be ARM64."
  }
  assert {
    condition = alltrue([
      module.keycloak.assign_public_ip, module.redis.assign_public_ip, module.gateway.assign_public_ip,
      module.eka_core.assign_public_ip, module.eka_worker.assign_public_ip, module.eka_edge.assign_public_ip,
      module.reconcile.assign_public_ip, module.ops_agent.assign_public_ip, module.prometheus.assign_public_ip,
      module.alertmanager.assign_public_ip,
    ])
    error_message = "Every service needs assign_public_ip (there is no NAT)."
  }
  assert {
    condition     = module.reconcile.log_retention_days == 1 && module.gateway.log_retention_days == 1 && aws_cloudwatch_log_group.db_bootstrap.retention_in_days == 1
    error_message = "Log retention must be 1 day."
  }

  # Sizes.
  assert {
    condition     = module.eka_core.cpu == "1024" && module.eka_core.memory == "2048"
    error_message = "EKA core must be 1 vCPU / 2 GB."
  }
  assert {
    condition = alltrue([for m in [module.reconcile, module.gateway, module.eka_edge, module.ops_agent, module.keycloak] :
    m.cpu == "512" && m.memory == "1024"])
    error_message = "JVM services and Keycloak must be 0.5 vCPU / 1 GB."
  }

  # Only public services sit behind the ALB; Prometheus, Alertmanager, Redis and EKA core/worker do not.
  assert {
    condition = alltrue([for m in [module.prometheus, module.alertmanager, module.redis, module.eka_core, module.eka_worker] :
    m.target_group_arn == null])
    error_message = "Internal services must not have a target group."
  }

  # Budgets: USD 5 and 20.
  assert {
    condition     = length(aws_budgets_budget.monthly) == 2 && aws_budgets_budget.monthly["5"].limit_amount == "5.00" && aws_budgets_budget.monthly["20"].limit_amount == "20.00"
    error_message = "Budgets must be USD 5 and USD 20 monthly."
  }

  # Keycloak admin is blocked at the ALB by default.
  assert {
    condition     = length(aws_lb_listener_rule.keycloak_admin_allow) == 0 && aws_lb_listener_rule.keycloak_admin_deny.action[0].fixed_response[0].status_code == "403"
    error_message = "Keycloak admin paths must be denied unless an allow-list is set."
  }
}

run "after_dns_validation_https_and_redirect" {
  command = plan

  variables {
    acm_dns_validated = true
  }

  assert {
    condition     = length(aws_lb_listener.https) == 1 && aws_lb_listener.https[0].port == 443 && aws_lb_listener.https[0].ssl_policy == "ELBSecurityPolicy-TLS13-1-2-2021-06"
    error_message = "With a validated certificate the HTTPS listener must exist with a TLS 1.3 policy."
  }
  assert {
    condition     = aws_lb_listener.http.default_action[0].type == "redirect" && aws_lb_listener.http.default_action[0].redirect[0].protocol == "HTTPS"
    error_message = "HTTP must redirect to HTTPS once the certificate is issued."
  }
  assert {
    condition     = aws_lb_listener.https[0].default_action[0].fixed_response[0].content_type == "text/html"
    error_message = "HTTPS default action must serve the landing page."
  }
}

run "missing_landing_file_uses_placeholder" {
  command = plan

  variables {
    landing_html_path = "tests/fixtures/does-not-exist.html"
  }

  assert {
    condition     = output.invariants.landing_body_chars > 0 && output.invariants.landing_body_chars <= 1024
    error_message = "A missing landing file must fall back to the built-in placeholder."
  }
}

run "landing_over_1024_chars_is_rejected" {
  command = plan

  variables {
    landing_html_path = "tests/fixtures/too-big.html"
  }

  expect_failures = [aws_lb_listener.http]
}

run "other_regions_are_rejected" {
  command = plan

  variables {
    region = "us-east-1"
  }

  expect_failures = [var.region]
}

run "account_id_must_be_12_digits" {
  command = plan

  variables {
    aws_account_id = "12345"
  }

  expect_failures = [var.aws_account_id]
}
