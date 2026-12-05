# D1 network: one VPC, two PUBLIC subnets, an internet gateway, and the free S3 gateway endpoint.
# There is deliberately NO NAT gateway (the Free Plan SCP blocks it) and NO interface endpoints (0.01 USD/hr/AZ each).
# Tasks get a public IP (assign_public_ip) to reach ECR, Bedrock, Secrets Manager and CloudWatch; security groups,
# not private subnets, keep them closed: nothing accepts inbound traffic except from the ALB and from each other.

resource "aws_vpc" "main" {
  #checkov:skip=CKV2_AWS_11:VPC flow logs cost money per GB and the stack lives for hours; ALB and app logs cover the demo.
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true # needed for Cloud Map private DNS and the S3 gateway endpoint

  tags = { Name = "${local.name}-vpc" }
}

# Lock down the default security group (nothing may use it by accident).
resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-default-unused" }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-igw" }
}

resource "aws_subnet" "public" {
  count = 2

  vpc_id            = aws_vpc.main.id
  availability_zone = var.availability_zones[count.index]
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index)
  # Off: only ECS tasks that ask for it (assign_public_ip) get a public IP; nothing else launched here does.
  map_public_ip_on_launch = false

  tags = { Name = "${local.name}-public-${var.availability_zones[count.index]}" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-public" }
}

# The only default route: straight to the internet gateway. No NAT anywhere.
resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.main.id
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# Free: S3 traffic (anchor bucket, EKA files, ECR image layers) stays on the AWS network.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.public.id]
  tags              = { Name = "${local.name}-s3-gateway" }
}
