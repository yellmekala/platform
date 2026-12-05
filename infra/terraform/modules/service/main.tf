# One Fargate service: log group, execution role, task role, ARM64 task definition, optional target group + host
# rule on the shared ALB, Cloud Map A record, and the ECS service. Used once per deployable in live/services.tf.

locals {
  full_name = "${var.name_prefix}-${var.name}"

  # Sorted so the rendered task definition is stable between plans (no spurious new revisions).
  environment = [for k in sort(keys(var.environment)) : { name = k, value = var.environment[k] }]
  secrets     = [for k in sort(keys(var.secrets)) : { name = k, valueFrom = var.secrets[k] }]

  container = merge(
    {
      name         = var.name
      image        = var.image
      essential    = true
      portMappings = [for p in var.container_ports : { containerPort = p, protocol = "tcp" }]
      environment  = local.environment
      secrets      = local.secrets
      stopTimeout  = var.stop_timeout
      mountPoints = [for v in var.efs_volumes : {
        sourceVolume  = v.name
        containerPath = v.container_path
        readOnly      = v.read_only
      }]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.this.name
          awslogs-region        = var.region
          awslogs-stream-prefix = var.name
        }
      }
    },
    var.command == null ? {} : { command = var.command },
    var.container_health_check == null ? {} : {
      healthCheck = {
        command     = var.container_health_check
        interval    = 30
        timeout     = 5
        retries     = 3
        startPeriod = 60
      }
    },
  )
}

# ------------------------------------------------------------------------------------------------------------ logs

resource "aws_cloudwatch_log_group" "this" {
  #checkov:skip=CKV_AWS_338:1-day retention is deliberate: demo logs, lowest cost, nothing kept after a session.
  #checkov:skip=CKV_AWS_158:CloudWatch default encryption; a KMS CMK adds cost and a 7-day deletion wait.
  name              = "/ecs/${local.full_name}"
  retention_in_days = var.log_retention_days
}

# ------------------------------------------------------------------------------------------------------------- IAM

locals {
  ecs_tasks_trust = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# Execution role: used by the ECS agent to pull the image, write logs and inject this service's secrets only.
resource "aws_iam_role" "execution" {
  name               = "${local.full_name}-exec"
  assume_role_policy = local.ecs_tasks_trust
}

resource "aws_iam_role_policy_attachment" "execution_managed" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "execution_secrets" {
  count = length(var.secret_arns) > 0 ? 1 : 0
  name  = "read-own-secrets"
  role  = aws_iam_role.execution.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "ReadThisServiceSecrets"
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = var.secret_arns
    }]
  })
}

# Task role: what the application itself may call. No statements = no AWS permissions at all.
resource "aws_iam_role" "task" {
  name               = "${local.full_name}-task"
  assume_role_policy = local.ecs_tasks_trust
}

resource "aws_iam_role_policy" "task" {
  count  = length(var.task_role_statements) > 0 ? 1 : 0
  name   = "app-permissions"
  role   = aws_iam_role.task.id
  policy = jsonencode({ Version = "2012-10-17", Statement = var.task_role_statements })
}

# ------------------------------------------------------------------------------------------------ task definition

resource "aws_ecs_task_definition" "this" {
  #checkov:skip=CKV_AWS_336:JVM and Python apps write to /tmp and model caches; read-only root fs is not supported by these images yet.
  family                   = local.full_name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.cpu
  memory                   = var.memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn

  # Graviton: about 20% cheaper than x86 on Fargate. Every image must be built for linux/arm64.
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  dynamic "volume" {
    for_each = var.efs_volumes
    content {
      name = volume.value.name
      efs_volume_configuration {
        file_system_id     = volume.value.file_system_id
        transit_encryption = "ENABLED"
        authorization_config {
          access_point_id = volume.value.access_point_id
          iam             = "ENABLED"
        }
      }
    }
  }

  container_definitions = jsonencode([local.container])
}

# ------------------------------------------------------------------------------------------ load balancer (optional)

resource "aws_lb_target_group" "this" {
  #checkov:skip=CKV_AWS_378:TLS terminates at the ALB (ACM certificate); ALB to task is HTTP inside the VPC, SG-restricted.
  count = var.load_balancer == null ? 0 : 1

  name                 = substr(local.full_name, 0, 32)
  port                 = var.load_balancer.container_port
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = var.vpc_id
  deregistration_delay = var.load_balancer.deregistration_delay

  health_check {
    enabled             = true
    path                = var.load_balancer.health_check_path
    port                = var.load_balancer.health_check_port
    protocol            = "HTTP"
    matcher             = var.load_balancer.health_check_matcher
    interval            = var.load_balancer.health_check_interval
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 5
  }
}

resource "aws_lb_listener_rule" "host" {
  count = var.load_balancer == null ? 0 : 1

  listener_arn = var.load_balancer.listener_arn
  priority     = var.load_balancer.priority

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this[0].arn
  }

  condition {
    host_header {
      values = var.load_balancer.host_headers
    }
  }
}

# -------------------------------------------------------------------------------------------------- service discovery

resource "aws_service_discovery_service" "this" {
  name = var.name

  dns_config {
    namespace_id   = var.service_discovery_namespace_id
    routing_policy = "MULTIVALUE"
    dns_records {
      type = "A"
      ttl  = 10
    }
  }
}

# --------------------------------------------------------------------------------------------------------- service

resource "aws_ecs_service" "this" {
  #checkov:skip=CKV_AWS_333:No NAT gateway (blocked by the Free Plan SCP): tasks need a public IP for ECR/Bedrock; SGs accept inbound only from the ALB and the tasks SG.
  name                   = var.name
  cluster                = var.cluster_arn
  task_definition        = aws_ecs_task_definition.this.arn
  desired_count          = var.desired_count
  launch_type            = "FARGATE"
  platform_version       = "LATEST" # 1.4.0+: needed for EFS volumes
  enable_execute_command = false
  propagate_tags         = "SERVICE"

  # One task per service: allow stop-then-start so a deploy never needs two tasks' worth of capacity.
  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 200

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  health_check_grace_period_seconds = var.load_balancer == null ? null : var.load_balancer.grace_period_seconds

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = var.security_group_ids
    assign_public_ip = true # no NAT gateway (blocked by the Free Plan SCP); SGs keep the task closed
  }

  dynamic "load_balancer" {
    for_each = var.load_balancer == null ? [] : [var.load_balancer]
    content {
      target_group_arn = aws_lb_target_group.this[0].arn
      container_name   = var.name
      container_port   = load_balancer.value.container_port
    }
  }

  service_registries {
    registry_arn = aws_service_discovery_service.this.arn
  }

  # scripts/live-up.sh and live-down.sh scale services between sessions; Terraform must not undo that.
  lifecycle {
    ignore_changes = [desired_count]
  }

  # ECS refuses a target group that is not attached to a listener yet.
  depends_on = [aws_lb_listener_rule.host]
}
