# D3 data: ONE PostgreSQL 17 instance (db.t4g.micro, gp3 20 GB, single-AZ, private) shared by every service, each with
# its own database and login role (created by the one-off db-bootstrap task, see db_bootstrap.tf). pgvector is an
# extension created per database by that task.

resource "aws_db_subnet_group" "main" {
  name       = "${local.name}-db"
  subnet_ids = aws_subnet.public[*].id # public subnets, but the instance is not publicly accessible and its SG is closed
}

resource "aws_db_parameter_group" "pg17" {
  name   = "${local.name}-pg17"
  family = "postgres17"

  # Default on PG 15+, stated so it is not lost: clients must use TLS (every URL here has sslmode=require).
  parameter {
    name  = "rds.force_ssl"
    value = "1"
  }

  parameter {
    name  = "log_min_duration_statement"
    value = "2000"
  }
}

resource "aws_db_instance" "main" {
  #checkov:skip=CKV_AWS_157:Single-AZ on purpose: Multi-AZ doubles the cost of a demo database.
  #checkov:skip=CKV_AWS_118:Enhanced monitoring adds a CloudWatch cost; not needed for demo sessions.
  #checkov:skip=CKV_AWS_129:Log exports create log groups with no expiry (stray cost); query logs via the console if needed.
  #checkov:skip=CKV_AWS_353:Performance Insights is not needed for a demo database.
  #checkov:skip=CKV_AWS_354:Performance Insights is off.
  #checkov:skip=CKV_AWS_293:Deletion protection off on purpose: the stack must be destroyable in one command.
  #checkov:skip=CKV2_AWS_30:Query logging is not exported (see CKV_AWS_129).
  identifier     = "${local.name}-pg"
  engine         = "postgres"
  engine_version = "17"
  instance_class = "db.t4g.micro"

  allocated_storage     = 20
  max_allocated_storage = 0 # no autoscaling: storage cost stays fixed
  storage_type          = "gp3"
  storage_encrypted     = true # AWS-managed key; free

  db_name  = "postgres"
  username = "platform_admin"
  # RDS creates and rotates the master password in Secrets Manager; it never appears in code or state.
  manage_master_user_password = true

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  parameter_group_name   = aws_db_parameter_group.pg17.name
  publicly_accessible    = false
  multi_az               = false

  iam_database_authentication_enabled = true
  auto_minor_version_upgrade          = true
  apply_immediately                   = true
  copy_tags_to_snapshot               = true

  # Destroyable in one command, nothing left behind.
  backup_retention_period  = 1
  delete_automated_backups = true
  skip_final_snapshot      = true
  deletion_protection      = false
}
