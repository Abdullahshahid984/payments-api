variable "name" {
  description = "Name prefix, e.g. payments-staging"
  type        = string
}

variable "region" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "public_subnet_ids" {
  type = list(string)
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "image_uri" {
  description = "Full image reference, pinned by digest: <repo>@sha256:..."
  type        = string
  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.image_uri))
    error_message = "image_uri must be pinned by digest (repo@sha256:<64 hex>). Tags are mutable and are not accepted."
  }
}

variable "ecr_repository_arn" {
  type = string
}

variable "table_name" {
  type = string
}

variable "table_arn" {
  type = string
}

variable "container_port" {
  type    = number
  default = 3000
}

variable "cpu" {
  type    = number
  default = 256
}

variable "memory" {
  type    = number
  default = 512
}

variable "desired_count" {
  type    = number
  default = 2
}

variable "log_retention_days" {
  type    = number
  default = 30
}

variable "domain_name" {
  description = "Public hostname for the API. With route53_zone_id set, a real ACM certificate is issued and DNS validated. Null means a self-signed demo certificate."
  type        = string
  default     = null
}

variable "route53_zone_id" {
  type    = string
  default = null
}

variable "alb_deletion_protection" {
  type    = bool
  default = true
}

variable "secret_recovery_window_days" {
  description = "Days a deleted secret stays recoverable. 0 deletes immediately (useful for teardown of a throwaway environment)."
  type        = number
  default     = 7
}
