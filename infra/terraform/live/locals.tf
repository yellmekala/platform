locals {
  name      = var.name
  namespace = "platform.internal" # Cloud Map private DNS: <service>.platform.internal

  # Public hostnames (ALB host rules + Porkbun CNAMEs).
  hosts = {
    reconcile = "reconcile.${var.domain}"
    eka       = "eka.${var.domain}"
    gateway   = "gateway.${var.domain}"
    auth      = "auth.${var.domain}"
    agent     = "agent.${var.domain}"
  }

  # Identity: tokens carry the PUBLIC issuer (KC_HOSTNAME is fixed), while services fetch keys and tokens over the
  # private Cloud Map name, so no call hairpins through the internet and the ALB.
  oidc_issuer  = "https://${local.hosts.auth}/realms/platform"
  kc_internal  = "http://keycloak.${local.namespace}:8080/realms/platform"
  kc_jwks_uri  = "${local.kc_internal}/protocol/openid-connect/certs"
  kc_token_uri = "${local.kc_internal}/protocol/openid-connect/token"

  # Images: one ECR repository per deployable; tag from image_tags or default_image_tag.
  ecr_repositories = ["reconcile-ai", "ai-gateway", "eka-core", "eka-edge", "ops-agent", "keycloak", "prometheus", "alertmanager"]
  image            = { for r in local.ecr_repositories : r => "${aws_ecr_repository.this[r].repository_url}:${lookup(var.image_tags, r, var.default_image_tag)}" }

  # Landing page for the ALB default action. The file is owned by platform/landing/; a placeholder keeps plan working
  # if it is ever missing. ALB fixed-response bodies are limited to 1024 characters (checked by a precondition).
  landing_path        = var.landing_html_path != "" ? var.landing_html_path : "${path.module}/../../../landing/index.html"
  landing_placeholder = "<!doctype html><html><head><meta charset=\"utf-8\"><title>${var.domain}</title></head><body><h1>${var.domain}</h1><p>Portfolio platform. Live windows only.</p></body></html>"
  landing_html        = fileexists(local.landing_path) ? file(local.landing_path) : local.landing_placeholder

  # Bedrock: the APAC inference profiles in Sydney plus the underlying foundation models in every region they route to.
  bedrock_foundation_models = distinct([for m in var.bedrock_profile_models : trimprefix(m, "apac.")])
  bedrock_resources = concat(
    [for m in var.bedrock_profile_models : "arn:aws:bedrock:${var.region}:${var.aws_account_id}:inference-profile/${m}"],
    flatten([for r in var.bedrock_foundation_regions : [for m in local.bedrock_foundation_models : "arn:aws:bedrock:${r}::foundation-model/${m}"]]),
  )
  bedrock_statement = {
    Sid      = "InvokeApacNova"
    Effect   = "Allow"
    Action   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"] # Converse / ConverseStream use these
    Resource = local.bedrock_resources
  }

  db_host = aws_db_instance.main.address
  jdbc    = { for db in ["reconcile", "gateway", "keycloak", "opsagent"] : db => "jdbc:postgresql://${local.db_host}:5432/${db}?sslmode=require" }

  common_spring_env = {
    SERVER_FORWARD_HEADERS_STRATEGY = "framework" # TLS ends at the ALB; trust X-Forwarded-*
  }
}
