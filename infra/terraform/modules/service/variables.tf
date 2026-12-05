variable "name" {
  description = "Service key: ECS service, container, Cloud Map record (<name>.platform.internal) and log stream prefix."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name))
    error_message = "name: lower-case letters, digits and hyphens, 2 to 21 characters."
  }
}

variable "name_prefix" {
  description = "Prefix for IAM roles, target groups and log groups (the stack name)."
  type        = string
}

variable "region" {
  description = "Region for the awslogs driver."
  type        = string
}

variable "cluster_arn" {
  description = "ECS cluster ARN."
  type        = string
}

variable "vpc_id" {
  description = "VPC of the target group."
  type        = string
}

variable "subnet_ids" {
  description = "Public subnets. There is no NAT, so tasks get a public IP to reach ECR, Bedrock and Secrets Manager."
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security groups of the task ENI."
  type        = list(string)
}

variable "image" {
  description = "Full image reference (repository:tag). Must be built for linux/arm64."
  type        = string
}

variable "cpu" {
  description = "Task CPU units (512 = 0.5 vCPU)."
  type        = number
  default     = 512
}

variable "memory" {
  description = "Task memory in MiB."
  type        = number
  default     = 1024
}

variable "desired_count" {
  description = "Task count at creation. Afterwards scripts/live-up.sh and live-down.sh own the count (ignore_changes)."
  type        = number
  default     = 1

  validation {
    condition     = var.desired_count >= 0 && var.desired_count <= 4
    error_message = "desired_count must be 0 to 4 for the demo account."
  }
}

variable "container_ports" {
  description = "Container ports, first one is the traffic port. Extra ports are management or metrics ports."
  type        = list(number)
  default     = []
}

variable "command" {
  description = "Container command override; null keeps the image default."
  type        = list(string)
  default     = null
}

variable "environment" {
  description = "Plain environment variables. Never put a secret here: use `secrets`."
  type        = map(string)
  default     = {}
}

variable "secrets" {
  description = "Environment variable name -> Secrets Manager valueFrom (ARN or ARN:json-key::)."
  type        = map(string)
  default     = {}
}

variable "secret_arns" {
  description = "Secret ARNs the execution role may read to inject `secrets` (least privilege: only this service's)."
  type        = list(string)
  default     = []
}

variable "task_role_statements" {
  description = "IAM policy statements for the task role (what the app itself may call). Empty: no permissions."
  type        = any
  default     = []
}

variable "efs_volumes" {
  description = "EFS access-point volumes to mount (transit encryption and IAM authorization always on)."
  type = list(object({
    name            = string
    file_system_id  = string
    access_point_id = string
    container_path  = string
    read_only       = bool
  }))
  default = []
}

variable "service_discovery_namespace_id" {
  description = "Cloud Map private DNS namespace id; the service registers <name>.<namespace> as an A record."
  type        = string
}

variable "load_balancer" {
  description = "ALB wiring. null: no target group and no listener rule (internal-only service)."
  type = object({
    listener_arn          = string
    priority              = number
    host_headers          = list(string)
    container_port        = number
    health_check_path     = string
    health_check_port     = optional(string, "traffic-port")
    health_check_matcher  = optional(string, "200")
    grace_period_seconds  = optional(number, 300)
    deregistration_delay  = optional(number, 30)
    health_check_interval = optional(number, 30)
  })
  default = null
}

variable "log_retention_days" {
  description = "CloudWatch log retention. 1 day: demo logs, cheapest, nothing kept after a session."
  type        = number
  default     = 1
}

variable "stop_timeout" {
  description = "Seconds ECS waits after SIGTERM before SIGKILL (graceful shutdown)."
  type        = number
  default     = 60
}

variable "container_health_check" {
  description = "Optional container health check command (CMD-SHELL form)."
  type        = list(string)
  default     = null
}
