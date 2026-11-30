output "state_bucket" {
  value = aws_s3_bucket.state.bucket
}

output "ecr_repository_url" {
  value = aws_ecr_repository.api.repository_url
}

output "role_arns" {
  description = "Copy these into the GitHub repository variables (see README)"
  value       = module.github_oidc.role_arns
}
