# Applied ONCE by a human with admin credentials, from a laptop. It creates what
# the pipeline needs before it can run: remote state bucket, container registry,
# GitHub OIDC provider and the pipeline roles. Everything else is applied by CI.
#
# This root keeps its own state in a local file (gitignored). After the first
# apply you can migrate it into the bucket it created if you want it remote too.

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = "payments-api", ManagedBy = "terraform", Layer = "bootstrap" }
  }
}

data "aws_caller_identity" "current" {}

locals {
  state_bucket_name = "payments-tfstate-${data.aws_caller_identity.current.account_id}"
}

# ---- remote state (shared by both environments, one key each) ----
resource "aws_s3_bucket" "state" {
  bucket        = local.state_bucket_name
  force_destroy = var.allow_teardown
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
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

data "aws_iam_policy_document" "state_tls_only" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state_tls_only.json
}

# ---- one image repository for both environments: build once, promote the digest ----
resource "aws_ecr_repository" "api" {
  name                 = var.ecr_repository_name
  image_tag_mutability = "IMMUTABLE" # a commit SHA tag can never be re-pointed
  force_delete         = var.allow_teardown

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "api" {
  repository = aws_ecr_repository.api.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 30 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 30 }
      action       = { type = "expire" }
    }]
  })
}

# ---- GitHub OIDC provider and pipeline roles ----
module "github_oidc" {
  source = "../modules/github_oidc"

  github_repository  = var.github_repository
  subject_prefix     = var.github_subject_prefix
  state_bucket_arn   = aws_s3_bucket.state.arn
  ecr_repository_arn = aws_ecr_repository.api.arn
  environments       = ["staging", "production"]
  region             = var.region
}
