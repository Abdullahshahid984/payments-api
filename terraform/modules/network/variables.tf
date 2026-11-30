variable "name" {
  description = "Name prefix, e.g. payments-staging"
  type        = string
}

variable "region" {
  type = string
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "az_count" {
  description = "Number of availability zones to spread across (ALB needs at least 2)"
  type        = number
  default     = 2
}

variable "single_nat_gateway" {
  description = "One shared NAT gateway (cheap, one AZ is a single point of failure) or one per AZ"
  type        = bool
  default     = true
}
