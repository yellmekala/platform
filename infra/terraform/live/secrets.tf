# Secrets Manager: one JSON secret per service (0.40 USD/month each, prorated; fewer secrets = lower idle cost), so each
# execution role can read only its own service's values. Values are generated here (random_password, tls) and never
# appear in code or outputs. They DO live in the Terraform state, which is why the state bucket is private, encrypted
# and TLS-only. recovery_window_in_days = 0 so `terraform destroy` really deletes them and a re-apply can reuse names.

# ---------------------------------------------------------------------------------------------- generated values

resource "random_password" "db" {
  # special = false: these go into JDBC/SQLAlchemy URLs and psql variables without escaping.
  for_each = toset(["reconcile_owner", "reconcile_app", "eka", "gateway", "keycloak", "opsagent"])
  length   = 32
  special  = false
}

resource "random_password" "kc_client" {
  for_each = toset(["svc_tenant_a", "svc_tenant_b", "ops_agent_gateway"])
  length   = 40
  special  = false
}

resource "random_password" "kc_admin" {
  length  = 32
  special = false
}

resource "random_password" "redis" {
  length  = 32
  special = false
}

resource "random_password" "eka_pseudonym" {
  length  = 48
  special = false
}

resource "random_password" "ops_webhook_token" {
  length  = 48
  special = false
}

# ai-gateway cache encryption key: base64 of 32 random bytes (GATEWAY_CACHE_KEY).
resource "random_bytes" "gateway_cache_key" {
  length = 32
}

# reconcile-ai audit anchor signing key: Ed25519, base64 PKCS#8 (private) and base64 X.509 (public), no PEM armour.
resource "tls_private_key" "anchor" {
  algorithm = "ED25519"
}

locals {
  pem_body = {
    private = replace(replace(replace(trimspace(tls_private_key.anchor.private_key_pem), "-----BEGIN PRIVATE KEY-----", ""), "-----END PRIVATE KEY-----", ""), "\n", "") # gitleaks:allow (PEM header literal, no key material)
    public  = replace(replace(replace(trimspace(tls_private_key.anchor.public_key_pem), "-----BEGIN PUBLIC KEY-----", ""), "-----END PUBLIC KEY-----", ""), "\n", "")
  }

  redis_base_url = "redis://:${random_password.redis.result}@redis.${local.namespace}:6379"

  # Secret JSON per service. Keys are referenced as "<arn>:<key>::" in task definitions.
  secret_values = {
    reconcile = {
      db_owner_password      = random_password.db["reconcile_owner"].result
      db_app_password        = random_password.db["reconcile_app"].result
      anchor_private_key     = local.pem_body.private
      anchor_public_key      = local.pem_body.public
      kc_svc_tenant_a_secret = random_password.kc_client["svc_tenant_a"].result
      kc_svc_tenant_b_secret = random_password.kc_client["svc_tenant_b"].result
    }
    gateway = {
      db_password      = random_password.db["gateway"].result
      redis_budget_url = "${local.redis_base_url}/0"
      redis_cache_url  = "${local.redis_base_url}/1"
      cache_key        = random_bytes.gateway_cache_key.base64
    }
    eka = {
      db_password      = random_password.db["eka"].result
      database_url     = "postgresql+psycopg://eka:${random_password.db["eka"].result}@${local.db_host}:5432/eka?sslmode=require"
      pseudonym_secret = random_password.eka_pseudonym.result
    }
    keycloak = {
      admin_password           = random_password.kc_admin.result
      db_password              = random_password.db["keycloak"].result
      svc_tenant_a_secret      = random_password.kc_client["svc_tenant_a"].result
      svc_tenant_b_secret      = random_password.kc_client["svc_tenant_b"].result
      ops_agent_gateway_secret = random_password.kc_client["ops_agent_gateway"].result
    }
    ops-agent = {
      db_password           = random_password.db["opsagent"].result
      gateway_client_secret = random_password.kc_client["ops_agent_gateway"].result
      webhook_token         = random_password.ops_webhook_token.result
    }
    alertmanager = {
      webhook_token = random_password.ops_webhook_token.result
    }
    redis = {
      password = random_password.redis.result
    }
  }
}

resource "aws_secretsmanager_secret" "service" {
  #checkov:skip=CKV_AWS_149:AWS-managed key (aws/secretsmanager); a KMS CMK adds 1 USD/month and a 7-day deletion wait.
  #checkov:skip=CKV2_AWS_57:Rotation is replaced by destroy-and-recreate: every session gets fresh random values.
  for_each = local.secret_values

  name                    = "${local.name}/${each.key}"
  description             = "Generated credentials for ${each.key} (JSON)."
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "service" {
  for_each = local.secret_values

  secret_id     = aws_secretsmanager_secret.service[each.key].id
  secret_string = jsonencode(each.value)
}

# OpenAI key for reconcile-ai embeddings (its embedding model is locked to text-embedding-3-small). Paid API: the
# owner puts the real value by CLI. Terraform writes a placeholder once so the task can start, then ignores the value.
#   aws secretsmanager put-secret-value --secret-id platform/reconcile-openai --secret-string "$OPENAI_API_KEY"
resource "aws_secretsmanager_secret" "reconcile_openai" {
  #checkov:skip=CKV_AWS_149:AWS-managed key; see above.
  #checkov:skip=CKV2_AWS_57:Owner-managed provider key; rotate at the provider.
  name                    = "${local.name}/reconcile-openai"
  description             = "OpenAI API key for reconcile-ai embeddings (owner sets the value by CLI)."
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "reconcile_openai" {
  secret_id     = aws_secretsmanager_secret.reconcile_openai.id
  secret_string = "REPLACE_WITH_AWS_CLI_PUT_SECRET_VALUE" # checkov:skip=CKV_SECRET_6:placeholder, real key set by owner via CLI

  lifecycle {
    ignore_changes = [secret_string]
  }
}

locals {
  secret_arn = { for k, s in aws_secretsmanager_secret.service : k => s.arn }
  # "<arn>:<json-key>::" for ECS `secrets` (AWSCURRENT version).
  sv = { for k, s in aws_secretsmanager_secret.service : k => { for key in keys(local.secret_values[k]) : key => "${s.arn}:${key}::" } }
}
