variable "github_repository" {
  description = "owner/name of the repository allowed to assume the roles"
  type        = string
}

variable "state_bucket_arn" {
  type = string
}

variable "ecr_repository_arn" {
  type = string
}

variable "environments" {
  description = "Environments that get their own deploy role, e.g. [\"staging\", \"production\"]"
  type        = list(string)
}

variable "name_prefix" {
  type    = string
  default = "payments"
}

variable "region" {
  type = string
}
