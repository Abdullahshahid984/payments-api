variable "environment" {
  description = "staging or production"
  type        = string
  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "environment must be staging or production."
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "image_uri" {
  description = "Image pinned by digest. Passed by the pipeline, never hard-coded in tfvars."
  type        = string
}

variable "ecr_repository_name" {
  type    = string
  default = "payments-api"
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "az_count" {
  type    = number
  default = 2
}

variable "single_nat_gateway" {
  type    = bool
  default = true
}

variable "desired_count" {
  type    = number
  default = 1
}

variable "cpu" {
  type    = number
  default = 256
}

variable "memory" {
  type    = number
  default = 512
}

variable "domain_name" {
  type    = string
  default = null
}

variable "route53_zone_id" {
  type    = string
  default = null
}

variable "alarm_email" {
  type    = string
  default = null
}

variable "deletion_protection" {
  description = "DynamoDB and ALB deletion protection. Keep true. Set false only for a deliberate teardown."
  type        = bool
  default     = true
}

variable "secret_recovery_window_days" {
  type    = number
  default = 7
}
