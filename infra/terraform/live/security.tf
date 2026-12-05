# Security groups (rules by SG id, not CIDR, except the ALB's internet ingress):
#   internet -> ALB         80, 443
#   ALB      -> tasks       traffic ports 8080/8095 and health ports 8081/9000/9464 only
#   tasks    -> tasks       listed service ports only (Cloud Map calls, Prometheus scrapes, Alertmanager -> ops-agent)
#   tasks    -> RDS         5432
#   tasks    -> EFS         2049
#   tasks    -> internet    443 (image pulls, Bedrock, Secrets Manager, CloudWatch, the public issuer URL)
# Nothing reaches a task from the internet directly even though tasks have public IPs.

resource "aws_security_group" "alb" {
  name_prefix = "${local.name}-alb-"
  description = "Public ALB: HTTP and HTTPS from the internet, to tasks only"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-alb" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  #checkov:skip=CKV_AWS_260:Public website; HTTPS from anywhere is the purpose of this ALB.
  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from the internet"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  #checkov:skip=CKV_AWS_260:HTTP only redirects to HTTPS (before the certificate is issued it serves the landing page and host rules).
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from the internet (redirected to HTTPS)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

locals {
  # Traffic ports (8080 apps, 8095 ops-agent) and health-check-only ports (8081 EKA edge mgmt, 9000 Keycloak mgmt,
  # 9464 gateway mgmt). Health ports carry no listener rule, so the public cannot reach them.
  alb_to_task_ports = toset(["8080", "8081", "8095", "9000", "9464"])
}

resource "aws_vpc_security_group_egress_rule" "alb_to_tasks" {
  for_each = local.alb_to_task_ports

  security_group_id            = aws_security_group.alb.id
  description                  = "ALB to tasks on ${each.value}"
  referenced_security_group_id = aws_security_group.tasks.id
  ip_protocol                  = "tcp"
  from_port                    = tonumber(each.value)
  to_port                      = tonumber(each.value)
}

resource "aws_security_group" "tasks" {
  name_prefix = "${local.name}-tasks-"
  description = "All Fargate tasks: inbound only from the ALB and from each other"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-tasks" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "tasks_from_alb" {
  for_each = local.alb_to_task_ports

  security_group_id            = aws_security_group.tasks.id
  description                  = "From the ALB on ${each.value}"
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = tonumber(each.value)
  to_port                      = tonumber(each.value)
}

locals {
  # Service-to-service ports over Cloud Map (tasks SG -> tasks SG only):
  #   6379 redis, 8000 eka-core, 8080 apps + keycloak, 8081 eka-edge mgmt (JWKS, metrics), 8095 ops-agent (Alertmanager
  #   webhook), 9000 keycloak metrics, 9090 prometheus (ops-agent queries), 9093 alertmanager, 9464 gateway mgmt.
  intra_service_ports = toset(["6379", "8000", "8080", "8081", "8095", "9000", "9090", "9093", "9464"])
}

resource "aws_vpc_security_group_ingress_rule" "tasks_intra" {
  for_each = local.intra_service_ports

  security_group_id            = aws_security_group.tasks.id
  description                  = "Service to service on ${each.value} (tasks SG only)"
  referenced_security_group_id = aws_security_group.tasks.id
  ip_protocol                  = "tcp"
  from_port                    = tonumber(each.value)
  to_port                      = tonumber(each.value)
}

resource "aws_vpc_security_group_egress_rule" "tasks_https" {
  security_group_id = aws_security_group.tasks.id
  description       = "HTTPS out (no NAT, no interface endpoints): ECR, Bedrock, Secrets Manager, logs, issuer"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "tasks_vpc" {
  security_group_id = aws_security_group.tasks.id
  description       = "Inside the VPC: other tasks, RDS 5432, EFS 2049"
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 0
  to_port           = 65535
}

resource "aws_vpc_security_group_egress_rule" "tasks_smtp" {
  count = var.ops_agent_smtp_host == "" ? 0 : 1

  security_group_id = aws_security_group.tasks.id
  description       = "ops-agent SMTP relay"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = var.ops_agent_smtp_port
  to_port           = var.ops_agent_smtp_port
}

resource "aws_security_group" "rds" {
  name_prefix = "${local.name}-rds-"
  description = "RDS PostgreSQL: 5432 from the tasks SG only"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-rds" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "rds_from_tasks" {
  security_group_id            = aws_security_group.rds.id
  description                  = "PostgreSQL from tasks"
  referenced_security_group_id = aws_security_group.tasks.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_security_group" "efs" {
  name_prefix = "${local.name}-efs-"
  description = "EFS shared logs: NFS 2049 from the tasks SG only"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-efs" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "efs_from_tasks" {
  security_group_id            = aws_security_group.efs.id
  description                  = "NFS from tasks"
  referenced_security_group_id = aws_security_group.tasks.id
  ip_protocol                  = "tcp"
  from_port                    = 2049
  to_port                      = 2049
}
