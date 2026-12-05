terraform {
  required_version = ">= 1.10" # S3 native locking (use_lockfile)

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  # State bucket from ../bootstrap. Bucket, key and region come from the git-ignored backend.hcl:
  #   terraform init -backend-config=backend.hcl
  # No DynamoDB table: S3 native locking (a .tflock object next to the state).
  backend "s3" {
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = var.region
  # Refuses to plan or apply against any other account. The id lives only in the git-ignored terraform.tfvars.
  allowed_account_ids = [var.aws_account_id]

  default_tags {
    tags = {
      project   = "portfolio-platform"
      env       = "demo"
      owner     = "portfolio"
      ttl       = var.ttl_tag
      managedby = "terraform"
    }
  }
}
