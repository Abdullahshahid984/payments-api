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

variable "subject_prefix" {
  description = <<-EOT
    Start of the OIDC subject claim GitHub sends for this repository. Null means the classic
    format "repo:<owner>/<name>". Newer repositories include immutable IDs instead, for example
    "repo:<owner>@<owner-id>/<name>@<repo-id>". Check the "sub" claim of a real workflow run.
  EOT
  type        = string
  default     = null
}
