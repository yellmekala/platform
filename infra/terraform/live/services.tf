# D2/D3 services: one modules/service call per deployable. All ARM64 Fargate, public subnets with a public IP (no NAT),
# Cloud Map name <service>.platform.internal, awslogs to /ecs/platform-<service> (1-day retention).
#
#   public (ALB host rule)                    internal only (Cloud Map)
#   reconcile.<domain> -> reconcile :8080     eka-core :8000, eka-worker, redis :6379,
#   eka.<domain>       -> eka-edge  :8080     prometheus :9090, alertmanager :9093
#   gateway.<domain>   -> gateway   :8080     (Prometheus/Alertmanager are NOT on the ALB)
#   auth.<domain>      -> keycloak  :8080
#   agent.<domain>     -> ops-agent :8095
#
# Sizes: JVM services 0.5 vCPU / 1 GB, EKA core 1 vCPU / 2 GB, Keycloak 0.5 / 1 GB, small infra tasks 0.25 / 0.5 GB.

locals {
  svc = {
    region       = var.region
    cluster_arn  = aws_ecs_cluster.main.arn
    vpc_id       = aws_vpc.main.id
    subnet_ids   = aws_subnet.public[*].id
    sgs          = [aws_security_group.tasks.id]
    namespace_id = aws_service_discovery_private_dns_namespace.main.id
  }

  efs_gateway_logs = {
    name            = "shared-logs"
    file_system_id  = aws_efs_file_system.logs.id
    access_point_id = aws_efs_access_point.gateway_logs.id
    container_path  = "/shared-logs/gateway"
  }

  efs_statement = {
    gateway = {
      Sid       = "WriteSharedGatewayLogs"
      Effect    = "Allow"
      Action    = ["elasticfilesystem:ClientMount", "elasticfilesystem:ClientWrite"]
      Resource  = aws_efs_file_system.logs.arn
      Condition = { StringEquals = { "elasticfilesystem:AccessPointArn" = aws_efs_access_point.gateway_logs.arn } }
    }
    ops_agent = {
      Sid       = "ReadSharedGatewayLogs"
      Effect    = "Allow"
      Action    = ["elasticfilesystem:ClientMount"] # no ClientWrite: read-only even if the mount flag were changed
      Resource  = aws_efs_file_system.logs.arn
      Condition = { StringEquals = { "elasticfilesystem:AccessPointArn" = aws_efs_access_point.gateway_logs.arn } }
    }
  }

  eka_files_statements = [
    {
      Sid      = "ListEkaFiles"
      Effect   = "Allow"
      Action   = ["s3:ListBucket"]
      Resource = aws_s3_bucket.eka_files.arn
    },
    {
      Sid      = "ReadWriteEkaFiles"
      Effect   = "Allow"
      Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
      Resource = "${aws_s3_bucket.eka_files.arn}/*"
    },
  ]

  eka_core_env = {
    EKA_ENVIRONMENT      = "prod"
    EKA_LOG_JSON         = "true"
    EKA_AUTH_MODE        = "gateway" # core trusts only tokens minted by the edge
    EKA_GATEWAY_JWKS_URL = "http://eka-edge.${local.namespace}:8081/actuator/jwks"
    EKA_STORAGE_BACKEND  = "s3"
    EKA_S3_BUCKET        = aws_s3_bucket.eka_files.bucket
    EKA_S3_REGION        = var.region
    EKA_CHAT_PROVIDER    = "bedrock"
    EKA_CHAT_MODEL       = var.eka_chat_model
    EKA_BEDROCK_REGION   = var.region
  }

  reconcile_via_gateway = var.reconcile_chat_route == "gateway"

  # Per-tenant platform-realm clients for the gateway and EKA calls (bracket keys keep the exact tenant id; the secret
  # is referenced by variable NAME only). Same shape as platform/scripts/golden/up.sh.
  reconcile_tenants = {
    "[tenant-a]" = { client-id = "svc-reconcile-tenant-a", client-secret-env = "KC_SVC_TENANT_A_SECRET" }
    "[tenant-b]" = { client-id = "svc-reconcile-tenant-b", client-secret-env = "KC_SVC_TENANT_B_SECRET" }
  }
}

# ---------------------------------------------------------------------------------------------------- Keycloak

module "keycloak" {
  source = "../modules/service"

  name                           = "keycloak"
  name_prefix                    = local.name
  region                         = local.svc.region
  cluster_arn                    = local.svc.cluster_arn
  vpc_id                         = local.svc.vpc_id
  subnet_ids                     = local.svc.subnet_ids
  security_group_ids             = local.svc.sgs
  service_discovery_namespace_id = local.svc.namespace_id
  desired_count                  = var.initial_desired_count

  # Thin image from platform/keycloak/Dockerfile.cloud: optimized build (postgres, health, metrics, local cache) with
  # realm-platform.cloud.json baked in (Fargate cannot bind-mount). Client secrets are ${KC_*} placeholders in the
  # realm file, resolved from these env vars at import.
  image           = local.image["keycloak"]
  cpu             = 512
  memory          = 1024
  container_ports = [8080, 9000]

  environment = {
    KC_HOSTNAME                 = "https://${local.hosts.auth}" # fixed public issuer, also for internal calls
    KC_PROXY_HEADERS            = "xforwarded"
    KC_HTTP_ENABLED             = "true" # TLS ends at the ALB
    KC_HEALTH_ENABLED           = "true"
    KC_METRICS_ENABLED          = "true"
    KC_DB                       = "postgres"
    KC_DB_URL                   = local.jdbc.keycloak
    KC_DB_USERNAME              = "keycloak"
    KC_BOOTSTRAP_ADMIN_USERNAME = "admin"
  }
  secrets = {
    KC_BOOTSTRAP_ADMIN_PASSWORD = local.sv.keycloak.admin_password
    KC_DB_PASSWORD              = local.sv.keycloak.db_password
    KC_SVC_TENANT_A_SECRET      = local.sv.keycloak.svc_tenant_a_secret
    KC_SVC_TENANT_B_SECRET      = local.sv.keycloak.svc_tenant_b_secret
    KC_OPS_AGENT_GATEWAY_SECRET = local.sv.keycloak.ops_agent_gateway_secret
  }
  secret_arns = [local.secret_arn.keycloak]

  load_balancer = {
    listener_arn         = local.rules_listener_arn
    priority             = 130
    host_headers         = [local.hosts.auth]
    container_port       = 8080
    health_check_path    = "/health/ready"
    health_check_port    = "9000" # management interface, never routed publicly
    grace_period_seconds = 600    # first start imports the realm and creates the schema on a t4g.micro
  }

  depends_on = [aws_secretsmanager_secret_version.service]
}

# ------------------------------------------------------------------------------------------------------- Redis

module "redis" {
  source = "../modules/service"

  name                           = "redis"
  name_prefix                    = local.name
  region                         = local.svc.region
  cluster_arn                    = local.svc.cluster_arn
  vpc_id                         = local.svc.vpc_id
  subnet_ids                     = local.svc.subnet_ids
  security_group_ids             = local.svc.sgs
  service_discovery_namespace_id = local.svc.namespace_id
  desired_count                  = var.initial_desired_count

  # A small Fargate task instead of ElastiCache: cheaper and fully destroyable. No persistence: budgets are
  # re-projected from Postgres by the gateway; the cache is disposable.
  image           = var.redis_image
  cpu             = 256
  memory          = 512
  container_ports = [6379]
  command = ["sh", "-c",
  "exec redis-server --requirepass \"$REDIS_PASSWORD\" --save '' --appendonly no --maxmemory 256mb --maxmemory-policy noeviction"]
  container_health_check = ["CMD-SHELL", "REDISCLI_AUTH=\"$REDIS_PASSWORD\" redis-cli ping | grep -q PONG"]

  secrets     = { REDIS_PASSWORD = local.sv.redis.password }
  secret_arns = [local.secret_arn.redis]

  depends_on = [aws_secretsmanager_secret_version.service]
}

# -------------------------------------------------------------------------------------------------- ai-gateway

module "gateway" {
  source = "../modules/service"

  name                           = "gateway"
  name_prefix                    = local.name
  region                         = local.svc.region
  cluster_arn                    = local.svc.cluster_arn
  vpc_id                         = local.svc.vpc_id
  subnet_ids                     = local.svc.subnet_ids
  security_group_ids             = local.svc.sgs
  service_discovery_namespace_id = local.svc.namespace_id
  desired_count                  = var.initial_desired_count

  image           = local.image["ai-gateway"]
  cpu             = 512
  memory          = 1024
  container_ports = [8080, 9464] # API; management (health + metrics, never on the ALB)

  environment = merge(local.common_spring_env, {
    SPRING_PROFILES_ACTIVE                    = "bedrock"
    GATEWAY_ROUTING_MODELS                    = var.gateway_routing_models
    GATEWAY_BEDROCK_REGION                    = var.region
    GATEWAY_EGRESS_ALLOWED_HOSTS              = "bedrock-runtime.${var.region}.amazonaws.com"
    GATEWAY_DB_URL                            = local.jdbc.gateway
    GATEWAY_DB_USER                           = "gateway"
    GATEWAY_JWT_ISSUER                        = local.oidc_issuer
    GATEWAY_JWT_JWK_SET_URI                   = local.kc_jwks_uri
    GATEWAY_JWT_AUDIENCE                      = "ai-gateway"
    GATEWAY_OUTBOX_RELAY_ENABLED              = "false" # no Kafka/MSK in the demo
    GATEWAY_TRACE_SAMPLING                    = "0.1"
    MANAGEMENT_SERVER_PORT                    = "9464"
    MANAGEMENT_ENDPOINT_HEALTH_PROBES_ENABLED = "true" # liveness group for the ALB; readiness (db, providers, budget) stays for ops-agent
    GATEWAY_CONSOLE_OIDC_ISSUER               = local.oidc_issuer
    GATEWAY_CONSOLE_OIDC_CLIENT_ID            = "gateway-console"
    GATEWAY_BUDGET_DEFAULT_COST_CEILING_USD   = var.gateway_budget_ceiling_usd
    GATEWAY_RATE_LIMIT_RPS                    = tostring(var.gateway_rate_limit_rps)
    GATEWAY_RATE_LIMIT_BURST                  = tostring(var.gateway_rate_limit_burst)
    GATEWAY_CONSOLE_ORIGINS                   = "https://${local.hosts.gateway}"
    # File log on EFS for ops-agent's searchLogs (same ECS JSON as stdout), kept small; stdout still goes to CloudWatch.
    LOGGING_FILE_NAME                            = "/shared-logs/gateway/gateway.log"
    LOGGING_STRUCTURED_FORMAT_FILE               = "ecs"
    LOGGING_LOGBACK_ROLLINGPOLICY_MAX_FILE_SIZE  = "10MB"
    LOGGING_LOGBACK_ROLLINGPOLICY_MAX_HISTORY    = "1"
    LOGGING_LOGBACK_ROLLINGPOLICY_TOTAL_SIZE_CAP = "30MB"
  })
  secrets = {
    GATEWAY_DB_PASSWORD      = local.sv.gateway.db_password
    GATEWAY_REDIS_BUDGET_URL = local.sv.gateway.redis_budget_url
    GATEWAY_REDIS_CACHE_URL  = local.sv.gateway.redis_cache_url
    GATEWAY_CACHE_KEY        = local.sv.gateway.cache_key
  }
  secret_arns = [local.secret_arn.gateway]

  # The gateway is the platform's model boundary: it holds the Bedrock rights.
  task_role_statements = [local.bedrock_statement, local.efs_statement.gateway]
  efs_volumes          = [merge(local.efs_gateway_logs, { read_only = false })]

  load_balancer = {
    listener_arn      = local.rules_listener_arn
    priority          = 120
    host_headers      = [local.hosts.gateway]
    container_port    = 8080
    health_check_path = "/actuator/health/liveness"
    health_check_port = "9464"
  }

  depends_on = [aws_secretsmanager_secret_version.service, aws_efs_mount_target.logs]
}

# --------------------------------------------------------------------------------------------------------- EKA

module "eka_core" {
  source = "../modules/service"

  name                           = "eka-core"
  name_prefix                    = local.name
  region                         = local.svc.region
  cluster_arn                    = local.svc.cluster_arn
  vpc_id                         = local.svc.vpc_id
  subnet_ids                     = local.svc.subnet_ids
  security_group_ids             = local.svc.sgs
  service_discovery_namespace_id = local.svc.namespace_id
  desired_count                  = var.initial_desired_count

  image           = local.image["eka-core"]
  cpu             = 1024
  memory          = 2048
  container_ports = [8000]

  environment = merge(local.eka_core_env, {
    EKA_COMPONENT       = "api"
    FORWARDED_ALLOW_IPS = var.vpc_cidr # only the edge (inside the VPC) may set X-Forwarded-*
  })
  secrets     = { EKA_DATABASE_URL = local.sv.eka.database_url }
  secret_arns = [local.secret_arn.eka]

  task_role_statements = concat([local.bedrock_statement], local.eka_files_statements)
  container_health_check = ["CMD-SHELL",
  "python -c \"import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health/live', timeout=2)\""]

  depends_on = [aws_secretsmanager_secret_version.service]
}

module "eka_worker" {
  source = "../modules/service"

  name                           = "eka-worker"
  name_prefix                    = local.name
  region                         = local.svc.region
  cluster_arn                    = local.svc.cluster_arn
  vpc_id                         = local.svc.vpc_id
  subnet_ids                     = local.svc.subnet_ids
  security_group_ids             = local.svc.sgs
  service_discovery_namespace_id = local.svc.namespace_id
  desired_count                  = var.initial_desired_count

  # Same image as the core; parses and embeds uploaded documents. No inbound port.
  image   = local.image["eka-core"]
  cpu     = 512
  memory  = 1024
  command = ["python", "-m", "eka.worker"]

  environment = merge(local.eka_core_env, { EKA_COMPONENT = "worker" })
  secrets     = { EKA_DATABASE_URL = local.sv.eka.database_url }
  secret_arns = [local.secret_arn.eka]

  task_role_statements = local.eka_files_statements

  depends_on = [aws_secretsmanager_secret_version.service]
}

module "eka_edge" {
  source = "../modules/service"

  name                           = "eka-edge"
  name_prefix                    = local.name
  region                         = local.svc.region
  cluster_arn                    = local.svc.cluster_arn
  vpc_id                         = local.svc.vpc_id
  subnet_ids                     = local.svc.subnet_ids
  security_group_ids             = local.svc.sgs
  service_discovery_namespace_id = local.svc.namespace_id
  desired_count                  = var.initial_desired_count

  # Java edge: validates platform-realm tokens, mints internal ES256 tokens for the core, serves the Angular UI
  # same-origin. Everything on eka.<domain> goes here.
  image           = local.image["eka-edge"]
  cpu             = 512
  memory          = 1024
  container_ports = [8080, 8081] # public; management (health, JWKS for the core, metrics)

  environment = merge(local.common_spring_env, {
    EKA_EDGE_CORE_URL                         = "http://eka-core.${local.namespace}:8000"
    EKA_EDGE_OIDC_ISSUER                      = local.oidc_issuer
    EKA_EDGE_OIDC_JWK_SET_URI                 = local.kc_jwks_uri
    EKA_EDGE_OIDC_AUDIENCE                    = "eka-api"
    EKA_EDGE_EPHEMERAL_KEY                    = "true" # one edge task; the core reads its JWKS from :8081
    EKA_EDGE_UI_CLIENT_ID                     = "eka-ui"
    MANAGEMENT_ENDPOINT_HEALTH_PROBES_ENABLED = "true"
  })
  secrets     = { EKA_EDGE_PSEUDONYM_SECRET = local.sv.eka.pseudonym_secret }
  secret_arns = [local.secret_arn.eka]

  load_balancer = {
    listener_arn      = local.rules_listener_arn
    priority          = 110
    host_headers      = [local.hosts.eka]
    container_port    = 8080
    health_check_path = "/actuator/health/liveness"
    health_check_port = "8081"
  }

  depends_on = [aws_secretsmanager_secret_version.service]
}

# ------------------------------------------------------------------------------------------------ reconcile-ai

module "reconcile" {
  source = "../modules/service"

  name                           = "reconcile"
  name_prefix                    = local.name
  region                         = local.svc.region
  cluster_arn                    = local.svc.cluster_arn
  vpc_id                         = local.svc.vpc_id
  subnet_ids                     = local.svc.subnet_ids
  security_group_ids             = local.svc.sgs
  service_discovery_namespace_id = local.svc.namespace_id
  desired_count                  = var.initial_desired_count

  image           = local.image["reconcile-ai"]
  cpu             = 512
  memory          = 1024
  container_ports = [8080]

  environment = merge(
    local.common_spring_env,
    {
      # gateway route: mock-llm leaves no direct chat model, so the only chat path is ai-gateway.
      SPRING_PROFILES_ACTIVE                    = local.reconcile_via_gateway ? "mock-llm" : "bedrock"
      DB_URL                                    = local.jdbc.reconcile
      DB_USER                                   = "reconcile"     # schema owner (Flyway)
      DB_APP_USER                               = "reconcile_app" # runtime role, subject to row-level security
      OIDC_ISSUER_URI                           = local.oidc_issuer
      OIDC_JWK_SET_URI                          = local.kc_jwks_uri
      OIDC_AUDIENCE                             = "reconcile-api"
      RECONCILE_SECURITY_UI_CLIENT_ID           = "reconcile-ui"
      MCP_ALLOWED_ORIGINS                       = "https://${local.hosts.reconcile}"
      MANAGEMENT_ENDPOINT_HEALTH_PROBES_ENABLED = "true"
      SERVER_SHUTDOWN                           = "graceful"
      KAFKA_ENABLED                             = "false"
      CACHE_ENABLED                             = "false"
      RERO_ENABLED                              = "false" # CUT; must answer 409
      TRACING_ENABLED                           = "false"
      SWAGGER_ENABLED                           = "false"
      GATEWAY_ENABLED                           = tostring(local.reconcile_via_gateway)
      GATEWAY_BASE_URL                          = "http://gateway.${local.namespace}:8080"
      GATEWAY_TOKEN_URI                         = local.kc_token_uri # checkov:skip=CKV_SECRET_6:URL, not a secret
      GATEWAY_TOKEN_SCOPE                       = "aud-ai-gateway"   # checkov:skip=CKV_SECRET_6:scope name, not a secret
      KNOWLEDGE_ENABLED                         = tostring(var.reconcile_knowledge_enabled)
      EKA_BASE_URL                              = "http://eka-edge.${local.namespace}:8080"
      KNOWLEDGE_TOKEN_URI                       = local.kc_token_uri
      KNOWLEDGE_FAIL_CLOSED                     = "false"
      SPRING_APPLICATION_JSON = jsonencode({ reconcile = {
        gateway   = { tenants = local.reconcile_tenants }
        knowledge = { tenants = local.reconcile_tenants }
      } })
    },
    local.reconcile_via_gateway ? {} : {
      AWS_REGION         = var.region
      BEDROCK_CHAT_MODEL = var.reconcile_bedrock_model
    },
    var.reconcile_audit_anchor_enabled ? {
      AUDIT_ANCHOR_ENABLED        = "true"
      AUDIT_ANCHOR_S3_BUCKET      = aws_s3_bucket.anchors[0].bucket
      AUDIT_ANCHOR_S3_REGION      = var.region
      AUDIT_ANCHOR_LOCK_MODE      = "GOVERNANCE" # deletable with bypass, so destroy works
      AUDIT_ANCHOR_RETENTION_DAYS = "1"
      AUDIT_ANCHOR_KEY_ID         = "anchor-key-1"
    } : { AUDIT_ANCHOR_ENABLED = "false" },
  )
  secrets = merge(
    {
      DB_PASSWORD            = local.sv.reconcile.db_owner_password
      DB_APP_PASSWORD        = local.sv.reconcile.db_app_password
      KC_SVC_TENANT_A_SECRET = local.sv.reconcile.kc_svc_tenant_a_secret
      KC_SVC_TENANT_B_SECRET = local.sv.reconcile.kc_svc_tenant_b_secret
      OPENAI_API_KEY         = aws_secretsmanager_secret.reconcile_openai.arn # embeddings only (locked to OpenAI)
    },
    var.reconcile_audit_anchor_enabled ? {
      AUDIT_ANCHOR_PRIVATE_KEY = local.sv.reconcile.anchor_private_key
      AUDIT_ANCHOR_PUBLIC_KEY  = local.sv.reconcile.anchor_public_key
    } : {},
  )
  secret_arns = [local.secret_arn.reconcile, aws_secretsmanager_secret.reconcile_openai.arn]

  task_role_statements = concat(
    var.reconcile_audit_anchor_enabled ? [{
      Sid      = "WriteAndReadAuditAnchors"
      Effect   = "Allow"
      Action   = ["s3:PutObject", "s3:PutObjectRetention", "s3:GetObject", "s3:GetObjectVersion", "s3:GetObjectRetention"]
      Resource = "${aws_s3_bucket.anchors[0].arn}/*"
    }] : [],
    local.reconcile_via_gateway ? [] : [local.bedrock_statement],
  )

  load_balancer = {
    listener_arn      = local.rules_listener_arn
    priority          = 100
    host_headers      = [local.hosts.reconcile]
    container_port    = 8080
    health_check_path = "/actuator/health/liveness"
  }

  depends_on = [aws_secretsmanager_secret_version.service, aws_secretsmanager_secret_version.reconcile_openai]
}

# --------------------------------------------------------------------------------------------------- ops-agent

module "ops_agent" {
  source = "../modules/service"

  name                           = "ops-agent"
  name_prefix                    = local.name
  region                         = local.svc.region
  cluster_arn                    = local.svc.cluster_arn
  vpc_id                         = local.svc.vpc_id
  subnet_ids                     = local.svc.subnet_ids
  security_group_ids             = local.svc.sgs
  service_discovery_namespace_id = local.svc.namespace_id
  desired_count                  = var.initial_desired_count

  # Cloud image from platform/ops-agent-cloud/Dockerfile: the ops-agent image plus the ai-gateway RUNBOOK.md baked in.
  image           = local.image["ops-agent"]
  cpu             = 512
  memory          = 1024
  container_ports = [8095]

  environment = merge(
    local.common_spring_env,
    {
      OPSAGENT_PORT                             = "8095"
      OPSAGENT_MODEL_MODE                       = "gateway" # never a provider key: the model is reached only through ai-gateway
      OPSAGENT_GATEWAY_URL                      = "http://gateway.${local.namespace}:8080"
      OPSAGENT_GATEWAY_READINESS                = "http://gateway.${local.namespace}:9464/actuator/health/readiness"
      OPSAGENT_GATEWAY_TOKEN_URI                = local.kc_token_uri
      OPSAGENT_GATEWAY_CLIENT_ID                = "ops-agent-gateway"
      OPSAGENT_JWT_ISSUER                       = local.oidc_issuer
      OPSAGENT_JWT_JWK_SET_URI                  = local.kc_jwks_uri
      OPSAGENT_JWT_AUDIENCE                     = "ops-agent"
      OPSAGENT_PROMETHEUS_URL                   = "http://prometheus.${local.namespace}:9090"
      OPSAGENT_LOG_DIR                          = "/shared-logs/gateway" # EFS, read-only: the gateway's ECS JSON file log
      OPSAGENT_RUNBOOK                          = "/app/runbook/RUNBOOK.md"
      OPSAGENT_LEGACY_WEBHOOK_ENABLED           = "true" # Alertmanager authenticates with the bearer token below
      OPSAGENT_LEGACY_TENANT                    = var.ops_agent_legacy_tenant
      OPSAGENT_DB_URL                           = local.jdbc.opsagent
      OPSAGENT_DB_USER                          = "opsagent"
      MANAGEMENT_ENDPOINT_HEALTH_PROBES_ENABLED = "true"
    },
    var.ops_agent_smtp_host == "" ? {} : {
      OPSAGENT_SMTP_HOST = var.ops_agent_smtp_host
      OPSAGENT_SMTP_PORT = tostring(var.ops_agent_smtp_port)
    },
  )
  secrets = {
    OPSAGENT_DB_PASSWORD           = local.sv["ops-agent"].db_password
    OPSAGENT_GATEWAY_CLIENT_SECRET = local.sv["ops-agent"].gateway_client_secret
    OPSAGENT_WEBHOOK_TOKEN         = local.sv["ops-agent"].webhook_token
  }
  secret_arns = [local.secret_arn["ops-agent"]]

  task_role_statements = [local.efs_statement.ops_agent]
  efs_volumes          = [merge(local.efs_gateway_logs, { read_only = true })]

  load_balancer = {
    listener_arn      = local.rules_listener_arn
    priority          = 140
    host_headers      = [local.hosts.agent]
    container_port    = 8095
    health_check_path = "/actuator/health/liveness"
  }

  depends_on = [aws_secretsmanager_secret_version.service, aws_efs_mount_target.logs]
}

# ----------------------------------------------------------------------------------------------- observability

module "prometheus" {
  source = "../modules/service"

  name                           = "prometheus"
  name_prefix                    = local.name
  region                         = local.svc.region
  cluster_arn                    = local.svc.cluster_arn
  vpc_id                         = local.svc.vpc_id
  subnet_ids                     = local.svc.subnet_ids
  security_group_ids             = local.svc.sgs
  service_discovery_namespace_id = local.svc.namespace_id
  desired_count                  = var.initial_desired_count

  # Thin image from platform/observability/cloud/prometheus: scrape config (Cloud Map dns_sd) and the ai-gateway alert
  # rules baked in. Ephemeral TSDB, 1-day retention. Internal only: ops-agent queries it, nothing public does.
  image           = local.image["prometheus"]
  cpu             = 256
  memory          = 512
  container_ports = [9090]
}

module "alertmanager" {
  source = "../modules/service"

  name                           = "alertmanager"
  name_prefix                    = local.name
  region                         = local.svc.region
  cluster_arn                    = local.svc.cluster_arn
  vpc_id                         = local.svc.vpc_id
  subnet_ids                     = local.svc.subnet_ids
  security_group_ids             = local.svc.sgs
  service_discovery_namespace_id = local.svc.namespace_id
  desired_count                  = var.initial_desired_count

  # Thin image from platform/observability/cloud/alertmanager: one route, the ops-agent webhook
  # (POST /alerts, bearer token written to a file from this env var at start).
  image           = local.image["alertmanager"]
  cpu             = 256
  memory          = 512
  container_ports = [9093]

  secrets     = { OPSAGENT_WEBHOOK_TOKEN = local.sv.alertmanager.webhook_token }
  secret_arns = [local.secret_arn.alertmanager]

  depends_on = [aws_secretsmanager_secret_version.service]
}
