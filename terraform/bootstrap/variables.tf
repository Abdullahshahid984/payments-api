variable "region" {
  type    = string
  default = "us-east-1"
}

variable "github_repository" {
  description = "owner/name of the GitHub repository, e.g. my-user/payments-api"
  type        = string
}

variable "ecr_repository_name" {
  type    = string
  default = "payments-api"
}

variable "allow_teardown" {
  description = "Lets terraform destroy remove a non-empty state bucket and ECR repo. Only for throwaway accounts."
  type        = bool
  default     = false
}

variable "github_subject_prefix" {
  description = "Start of GitHub's OIDC sub claim, see modules/github_oidc. Null uses repo:<owner>/<name>."
  type        = string
  default     = null
}
