# D5 bootstrap: the one S3 bucket that holds Terraform state for the live root (and any later root).
# This root keeps its OWN state locally (bootstrap/terraform.tfstate, git-ignored): the bucket cannot hold the state
# of the Terraform that creates it. Apply once; keep the bucket when the live stack is destroyed.
#
# The bucket name comes from bucket_prefix + a random suffix, so no account id is ever written into code.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region              = var.region
  allowed_account_ids = [var.aws_account_id]

  default_tags {
    tags = {
      project   = "portfolio-platform"
      env       = "demo"
      owner     = "portfolio"
      component = "tf-state"
      managedby = "terraform"
    }
  }
}

resource "aws_s3_bucket" "state" {
  #checkov:skip=CKV_AWS_18:Access logging would need a second bucket; state access is audited by CloudTrail management events.
  #checkov:skip=CKV_AWS_144:Cross-region replication is blocked by the RegionFloor SCP (ap-southeast-2 only).
  #checkov:skip=CKV2_AWS_62:No consumers need event notifications for the state bucket.
  #checkov:skip=CKV_AWS_145:SSE-S3 (AES256) is enough for a demo state bucket; a KMS CMK adds 1 USD/month and a 7-day deletion wait.
  bucket_prefix = var.bucket_prefix
  # Requested for the demo account: `terraform destroy` here really removes the bucket and every state version.
  # Only destroy bootstrap after every other root is destroyed.
  force_destroy = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Old state versions are kept for 30 days (enough to roll back a bad apply), then expire.
resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"
    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }

  depends_on = [aws_s3_bucket_versioning.state]
}

# TLS only: state can hold secrets (random passwords, the anchor key), so it never travels in clear text.
resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.state]
}
