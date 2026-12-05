variable "aws_account_id" {
  description = "The only account this root may touch (provider allowed_account_ids). Set it in the git-ignored terraform.tfvars, never in code."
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

variable "bucket_prefix" {
  description = "Prefix of the state bucket name; AWS appends a unique suffix (max 37 characters)."
  type        = string
  default     = "portfolio-platform-tfstate-"

  validation {
    condition     = length(var.bucket_prefix) <= 37 && can(regex("^[a-z0-9.-]+$", var.bucket_prefix))
    error_message = "bucket_prefix: lower-case letters, digits, dots and hyphens; at most 37 characters."
  }
}
