terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  # Partial backend. Bucket, key and region come from env/<name>.backend.hcl, so
  # staging and production each get their own state file. `use_lockfile` is S3
  # native locking (Terraform 1.10+): a .tflock object next to the state, no
  # DynamoDB lock table to run.
  backend "s3" {
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "payments-api"
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}
