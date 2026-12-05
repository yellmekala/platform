# One-off DB bootstrap: an ECS task definition (Postgres client image) that runs sql/bootstrap.sql against RDS as the
# master user. Creates one login role + database per service, sets their passwords from Secrets Manager, and creates
# the pgvector (and reconcile's hstore/uuid-ossp) extensions. Not a service: run it once after the first apply and
# again only if a password changes (terraform output db_bootstrap_run_task_command).

resource "aws_cloudwatch_log_group" "db_bootstrap" {
  #checkov:skip=CKV_AWS_338:1-day retention is deliberate for the demo.
  #checkov:skip=CKV_AWS_158:CloudWatch default encryption; a KMS CMK adds cost.
  name              = "/ecs/${local.name}-db-bootstrap"
  retention_in_days = 1
}

resource "aws_iam_role" "db_bootstrap_execution" {
  name = "${local.name}-db-bootstrap-exec"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "db_bootstrap_execution" {
  role       = aws_iam_role.db_bootstrap_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "db_bootstrap_secrets" {
  name = "read-db-secrets"
  role = aws_iam_role.db_bootstrap_execution.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "ReadMasterAndServiceDbSecrets"
      Effect = "Allow"
      Action = ["secretsmanager:GetSecretValue"]
      Resource = [
        aws_db_instance.main.master_user_secret[0].secret_arn,
        local.secret_arn.reconcile,
        local.secret_arn.eka,
        local.secret_arn.gateway,
        local.secret_arn.keycloak,
        local.secret_arn["ops-agent"],
      ]
    }]
  })
}

resource "aws_ecs_task_definition" "db_bootstrap" {
  #checkov:skip=CKV_AWS_336:psql writes its history/temp files; the task runs for seconds.
  family                   = "${local.name}-db-bootstrap"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = aws_iam_role.db_bootstrap_execution.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([{
    name      = "psql"
    image     = var.psql_image
    essential = true
    # The SQL travels as a plain env var (it holds no secret); passwords arrive as injected secrets and are passed to
    # psql as variables, never interpolated by the shell into SQL text.
    command = ["sh", "-c", join(" ", [
      "printf '%s\\n' \"$BOOTSTRAP_SQL\" | psql -X -v ON_ERROR_STOP=1",
      "-v reconcile_owner_pw=\"$RECONCILE_OWNER_PW\" -v reconcile_app_pw=\"$RECONCILE_APP_PW\"",
      "-v eka_pw=\"$EKA_PW\" -v gateway_pw=\"$GATEWAY_PW\" -v keycloak_pw=\"$KEYCLOAK_PW\" -v opsagent_pw=\"$OPSAGENT_PW\"",
    ])]
    environment = [
      { name = "PGHOST", value = aws_db_instance.main.address },
      { name = "PGPORT", value = tostring(aws_db_instance.main.port) },
      { name = "PGDATABASE", value = "postgres" },
      { name = "PGSSLMODE", value = "require" },
      { name = "BOOTSTRAP_SQL", value = file("${path.module}/sql/bootstrap.sql") },
    ]
    secrets = [
      { name = "PGUSER", valueFrom = "${aws_db_instance.main.master_user_secret[0].secret_arn}:username::" },
      { name = "PGPASSWORD", valueFrom = "${aws_db_instance.main.master_user_secret[0].secret_arn}:password::" },
      { name = "RECONCILE_OWNER_PW", valueFrom = local.sv.reconcile.db_owner_password },
      { name = "RECONCILE_APP_PW", valueFrom = local.sv.reconcile.db_app_password },
      { name = "EKA_PW", valueFrom = local.sv.eka.db_password },
      { name = "GATEWAY_PW", valueFrom = local.sv.gateway.db_password },
      { name = "KEYCLOAK_PW", valueFrom = local.sv.keycloak.db_password },
      { name = "OPSAGENT_PW", valueFrom = local.sv["ops-agent"].db_password },
    ]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.db_bootstrap.name
        awslogs-region        = var.region
        awslogs-stream-prefix = "psql"
      }
    }
  }])
}
