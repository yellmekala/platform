# --------------------------------------------------------------------------------------------------- account guard

variable "aws_account_id" {
  description = "The only account this root may touch. Set only in the git-ignored terraform.tfvars."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be 12 digits."
  }
}

variable "region" {
  description = "AWS region. The account's RegionFloor SCP allows ap-southeast-2 only."
  type        = string
  default     = "ap-southeast-2"

  validation {
    condition     = var.region == "ap-southeast-2"
    error_message = "Only ap-southeast-2 is allowed (RegionFloor SCP)."
  }
}

variable "ttl_tag" {
  description = "Value of the `ttl` tag: the date by which this stack should be destroyed."
  type        = string
  default     = "destroy-after-session"
}

variable "name" {
  description = "Stack name: ECS cluster, RDS identifier prefix, IAM role prefix."
  type        = string
  default     = "platform"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,10}$", var.name))
    error_message = "name: lower-case letters, digits and hyphens, at most 11 characters."
  }
}

# --------------------------------------------------------------------------------------------------------- network

variable "vpc_cidr" {
  description = "VPC CIDR. Two /24 public subnets are carved from it."
  type        = string
  default     = "10.40.0.0/16"
}

variable "availability_zones" {
  description = "Two AZs for the ALB (it needs two) and the RDS subnet group."
  type        = list(string)
  default     = ["ap-southeast-2a", "ap-southeast-2b"]

  validation {
    condition     = length(var.availability_zones) == 2
    error_message = "Exactly two availability zones."
  }
}

# ------------------------------------------------------------------------------------------------------- DNS / TLS

variable "domain" {
  description = "Apex domain (registered and hosted at Porkbun, not Route 53)."
  type        = string
  default     = "attestlab.pro"
}

variable "acm_dns_validated" {
  description = <<-EOT
    false (first apply): the certificate is requested, its validation CNAME is printed, the HTTP listener serves the
    host rules and the HTTPS listener does not exist yet. Add the CNAME at Porkbun, wait for ISSUED, then set true:
    Terraform waits for validation, creates the HTTPS listener, moves the host rules to it and makes HTTP redirect.
  EOT
  type        = bool
  default     = false
}

variable "landing_html_path" {
  description = "HTML served as the ALB default action (apex and unknown hosts). Empty: platform/landing/index.html. Must be <= 1024 characters (ALB fixed-response limit)."
  type        = string
  default     = ""
}

variable "keycloak_admin_allowed_cidrs" {
  description = "Source CIDRs that may reach Keycloak /admin and the master realm through the ALB. Empty: blocked for everyone (use a temporary /32 when you need the console)."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.keycloak_admin_allowed_cidrs) <= 3 && alltrue([for c in var.keycloak_admin_allowed_cidrs : can(cidrhost(c, 0))])
    error_message = "At most 3 valid CIDRs (ALB rule condition limit)."
  }
}

# ----------------------------------------------------------------------------------------------------------- images

variable "default_image_tag" {
  description = "Image tag used for every ECR image unless image_tags overrides it (use the git sha; repos are immutable)."
  type        = string
  default     = "initial"
}

variable "image_tags" {
  description = "Per-repository tag override, e.g. { reconcile-ai = \"abc1234\" }."
  type        = map(string)
  default     = {}
}

variable "redis_image" {
  description = "Public Redis image (ECR Public mirror of the Docker official image; multi-arch)."
  type        = string
  default     = "public.ecr.aws/docker/library/redis:7.4-alpine"
}

variable "psql_image" {
  description = "Public Postgres client image for the one-off DB bootstrap task (multi-arch)."
  type        = string
  default     = "public.ecr.aws/docker/library/postgres:17-alpine"
}

# ----------------------------------------------------------------------------------------------------------- scaling

variable "initial_desired_count" {
  description = "Task count of every service when it is first created. Keep 0 for the first apply (images not pushed yet); afterwards scripts/live-up.sh and live-down.sh own the count."
  type        = number
  default     = 0

  validation {
    condition     = var.initial_desired_count >= 0 && var.initial_desired_count <= 1
    error_message = "initial_desired_count must be 0 or 1."
  }
}

# ----------------------------------------------------------------------------------------------------------- models

variable "bedrock_profile_models" {
  description = "APAC inference profile ids the platform may invoke (ap-southeast-2 routes them across six APAC regions)."
  type        = list(string)
  default     = ["apac.amazon.nova-micro-v1:0", "apac.amazon.nova-lite-v1:0"]
}

variable "bedrock_foundation_regions" {
  description = "Every region an APAC inference profile may route to. Missing one gives random AccessDenied."
  type        = list(string)
  default     = ["ap-northeast-1", "ap-northeast-2", "ap-northeast-3", "ap-south-1", "ap-southeast-1", "ap-southeast-2"]
}

variable "eka_chat_model" {
  description = "Bedrock model id for EKA core answers."
  type        = string
  default     = "apac.amazon.nova-lite-v1:0"
}

variable "reconcile_chat_route" {
  description = "gateway: reconcile-ai calls the model only through ai-gateway (mock-llm profile, no Bedrock rights). bedrock: reconcile-ai calls Bedrock directly with its own task-role rights."
  type        = string
  default     = "gateway"

  validation {
    condition     = contains(["gateway", "bedrock"], var.reconcile_chat_route)
    error_message = "reconcile_chat_route must be gateway or bedrock."
  }
}

variable "reconcile_bedrock_model" {
  description = "Bedrock model for reconcile-ai when reconcile_chat_route = bedrock."
  type        = string
  default     = "apac.amazon.nova-lite-v1:0"
}

variable "reconcile_knowledge_enabled" {
  description = "reconcile-ai calls EKA (POST /api/v1/search) for procedure knowledge."
  type        = bool
  default     = true
}

variable "reconcile_audit_anchor_enabled" {
  description = "reconcile-ai anchors signed audit-chain heads in an S3 Object Lock bucket (GOVERNANCE, 1 day)."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------------------------------------------------- ai-gateway

variable "gateway_routing_models" {
  description = "GATEWAY_ROUTING_MODELS: model keys from the gateway catalogue (bedrock-nova-micro = amazon.nova-micro-v1:0, in-region)."
  type        = string
  default     = "bedrock-nova-micro"
}

variable "gateway_budget_ceiling_usd" {
  description = "Per-tenant daily cost ceiling (GATEWAY_BUDGET_DEFAULT_COST_CEILING_USD). Over it: 429."
  type        = string
  default     = "0.20"
}

variable "gateway_rate_limit_rps" {
  description = "Per-tenant sustained requests per second."
  type        = number
  default     = 2
}

variable "gateway_rate_limit_burst" {
  description = "Per-tenant burst."
  type        = number
  default     = 5
}

# ----------------------------------------------------------------------------------------------------------- ops-agent

variable "ops_agent_smtp_host" {
  description = "Plain SMTP relay for ops-agent summary mail. Empty: not wired (ops-agent has no SMTP auth/TLS settings, so SES SMTP cannot be used yet); runs are still recorded."
  type        = string
  default     = ""
}

variable "ops_agent_smtp_port" {
  description = "SMTP port when ops_agent_smtp_host is set."
  type        = number
  default     = 25
}

variable "ops_agent_legacy_tenant" {
  description = "Tenant that owns runs started by Alertmanager's bearer-token webhook (OPSAGENT_LEGACY_TENANT)."
  type        = string
  default     = "tenant-a"
}

# ----------------------------------------------------------------------------------------------------------- budgets

variable "budget_alert_emails" {
  description = "E-mail addresses for the USD 5 and USD 20 budget alerts. Set only in the git-ignored terraform.tfvars. Empty: budgets exist without notifications."
  type        = list(string)
  default     = []
  sensitive   = true
}

variable "budget_limits_usd" {
  description = "Monthly cost budgets (USD)."
  type        = list(number)
  default     = [5, 20]
}
