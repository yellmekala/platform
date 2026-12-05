# S3: reconcile-ai audit anchors (Object Lock) and EKA document files. EFS: shared gateway log files for ops-agent.
# Bucket names come from bucket_prefix + a random suffix (no account id in code).

# ------------------------------------------------------------------------------------- reconcile-ai audit anchors

resource "aws_s3_bucket" "anchors" {
  #checkov:skip=CKV_AWS_18:Access logging needs another bucket; the anchors are themselves the audit record.
  #checkov:skip=CKV_AWS_144:Cross-region replication is blocked by the RegionFloor SCP.
  #checkov:skip=CKV_AWS_145:SSE-S3; a KMS CMK adds cost and a 7-day deletion wait.
  #checkov:skip=CKV2_AWS_62:No event consumers.
  count = var.reconcile_audit_anchor_enabled ? 1 : 0

  bucket_prefix       = "${local.name}-reconcile-anchors-"
  object_lock_enabled = true
  # The provider empties every version with governance bypass on destroy. GOVERNANCE (not COMPLIANCE) is what makes
  # that possible: a COMPLIANCE-locked object could not be deleted by anyone until it expires.
  force_destroy = true
}

resource "aws_s3_bucket_versioning" "anchors" {
  count  = var.reconcile_audit_anchor_enabled ? 1 : 0
  bucket = aws_s3_bucket.anchors[0].id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_object_lock_configuration" "anchors" {
  count  = var.reconcile_audit_anchor_enabled ? 1 : 0
  bucket = aws_s3_bucket.anchors[0].id
  rule {
    default_retention {
      mode = "GOVERNANCE"
      days = 1
    }
  }
  depends_on = [aws_s3_bucket_versioning.anchors]
}

resource "aws_s3_bucket_server_side_encryption_configuration" "anchors" {
  count  = var.reconcile_audit_anchor_enabled ? 1 : 0
  bucket = aws_s3_bucket.anchors[0].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "anchors" {
  count                   = var.reconcile_audit_anchor_enabled ? 1 : 0
  bucket                  = aws_s3_bucket.anchors[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "anchors" {
  count  = var.reconcile_audit_anchor_enabled ? 1 : 0
  bucket = aws_s3_bucket.anchors[0].id
  rule {
    id     = "expire-after-lock"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 2
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
  depends_on = [aws_s3_bucket_versioning.anchors]
}

resource "aws_s3_bucket_policy" "anchors" {
  count  = var.reconcile_audit_anchor_enabled ? 1 : 0
  bucket = aws_s3_bucket.anchors[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.anchors[0].arn, "${aws_s3_bucket.anchors[0].arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.anchors]
}

# ------------------------------------------------------------------------------------------------ EKA files

resource "aws_s3_bucket" "eka_files" {
  #checkov:skip=CKV_AWS_18:Access logging needs another bucket; EKA audits uploads in its own database.
  #checkov:skip=CKV_AWS_144:Cross-region replication is blocked by the RegionFloor SCP.
  #checkov:skip=CKV_AWS_145:SSE-S3; a KMS CMK adds cost and a 7-day deletion wait.
  #checkov:skip=CKV2_AWS_62:No event consumers (the EKA worker polls Postgres).
  bucket_prefix = "${local.name}-eka-files-"
  force_destroy = true
}

resource "aws_s3_bucket_versioning" "eka_files" {
  bucket = aws_s3_bucket.eka_files.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "eka_files" {
  bucket = aws_s3_bucket.eka_files.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "eka_files" {
  bucket                  = aws_s3_bucket.eka_files.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "eka_files" {
  bucket = aws_s3_bucket.eka_files.id
  rule {
    id     = "expire-old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 1
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
  depends_on = [aws_s3_bucket_versioning.eka_files]
}

resource "aws_s3_bucket_policy" "eka_files" {
  bucket = aws_s3_bucket.eka_files.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.eka_files.arn, "${aws_s3_bucket.eka_files.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.eka_files]
}

# ---------------------------------------------------------------------------------------------- EFS shared logs
# ops-agent's searchLogs tool reads ECS-JSON log FILES (*.log, *.jsonl) from OPSAGENT_LOG_DIR; it has no Loki or
# CloudWatch client. ai-gateway writes a rolling file log here (as well as stdout to CloudWatch) and ops-agent mounts
# the same access point read-only. Costs cents: a few MB on EFS Standard; mount targets are free.

resource "aws_efs_file_system" "logs" {
  #checkov:skip=CKV_AWS_184:AWS-managed key (aws/elasticfilesystem); a CMK adds cost and a 7-day deletion wait.
  encrypted        = true
  performance_mode = "generalPurpose"
  throughput_mode  = "bursting"

  tags = { Name = "${local.name}-shared-logs" }
}

resource "aws_efs_mount_target" "logs" {
  count           = 2
  file_system_id  = aws_efs_file_system.logs.id
  subnet_id       = aws_subnet.public[count.index].id
  security_groups = [aws_security_group.efs.id]
}

# Both distroless images run as nonroot (65532). The access point pins that identity and creates the directory.
resource "aws_efs_access_point" "gateway_logs" {
  file_system_id = aws_efs_file_system.logs.id

  posix_user {
    uid = 65532
    gid = 65532
  }

  root_directory {
    path = "/gateway-logs"
    creation_info {
      owner_uid   = 65532
      owner_gid   = 65532
      permissions = "0755"
    }
  }

  tags = { Name = "${local.name}-gateway-logs" }
}

# TLS only; who may mount or write is decided by each task role (gateway: mount + write, ops-agent: mount only).
resource "aws_efs_file_system_policy" "logs" {
  file_system_id = aws_efs_file_system.logs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = { AWS = "*" }
      Action    = "*"
      Resource  = aws_efs_file_system.logs.arn
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
}
