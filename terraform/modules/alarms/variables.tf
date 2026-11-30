variable "name" {
  type = string
}

variable "alb_arn_suffix" {
  type = string
}

variable "target_group_arn_suffix" {
  type = string
}

variable "table_name" {
  type = string
}

variable "alarm_email" {
  description = "Optional email for the SNS subscription. It must be confirmed by clicking the link AWS sends."
  type        = string
  default     = null
}

variable "http_5xx_threshold" {
  type    = number
  default = 5
}
