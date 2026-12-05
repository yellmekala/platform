# ECS cluster (Fargate only) and the Cloud Map private DNS namespace used for every service-to-service call.

resource "aws_ecs_cluster" "main" {
  #checkov:skip=CKV_AWS_65:Container Insights is billed per metric; CloudWatch logs and Prometheus cover the demo.
  name = local.name

  setting {
    name  = "containerInsights"
    value = "disabled"
  }
}

resource "aws_ecs_cluster_capacity_providers" "main" {
  cluster_name       = aws_ecs_cluster.main.name
  capacity_providers = ["FARGATE"]

  default_capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
  }
}

# A private Route 53 zone behind the scenes (about 0.50 USD/month). Records: <service>.platform.internal (A, TTL 10).
resource "aws_service_discovery_private_dns_namespace" "main" {
  name        = local.namespace
  description = "Service-to-service names for the platform stack"
  vpc         = aws_vpc.main.id
}
