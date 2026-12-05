output "service_name" {
  description = "ECS service name."
  value       = aws_ecs_service.this.name
}

output "task_definition_arn" {
  description = "Task definition ARN (with revision)."
  value       = aws_ecs_task_definition.this.arn
}

output "task_definition_family" {
  description = "Task definition family."
  value       = aws_ecs_task_definition.this.family
}

output "cpu_architecture" {
  description = "Runtime CPU architecture of the task definition (always ARM64)."
  value       = one(aws_ecs_task_definition.this.runtime_platform).cpu_architecture
}

output "assign_public_ip" {
  description = "Whether the service's tasks get a public IP (true: there is no NAT)."
  value       = one(aws_ecs_service.this.network_configuration).assign_public_ip
}

output "cpu" {
  description = "Task CPU units."
  value       = aws_ecs_task_definition.this.cpu
}

output "memory" {
  description = "Task memory MiB."
  value       = aws_ecs_task_definition.this.memory
}

output "task_role_arn" {
  description = "Task role ARN."
  value       = aws_iam_role.task.arn
}

output "execution_role_arn" {
  description = "Execution role ARN."
  value       = aws_iam_role.execution.arn
}

output "target_group_arn" {
  description = "Target group ARN, or null for internal-only services."
  value       = one(aws_lb_target_group.this[*].arn)
}

output "log_group_name" {
  description = "CloudWatch log group."
  value       = aws_cloudwatch_log_group.this.name
}

output "log_retention_days" {
  description = "Log retention in days."
  value       = aws_cloudwatch_log_group.this.retention_in_days
}
