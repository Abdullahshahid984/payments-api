# Terraform creates the secret container only. The value is put there by a human
# or the provider's rotation tooling (scripts/seed-secret.sh), so it never passes
# through Terraform state or a CI log. ECS reads it at task start (see task.tf).
resource "aws_secretsmanager_secret" "provider_api_key" {
  name                    = "${var.name}/provider-api-key"
  description             = "Payment provider API key for ${var.name}"
  recovery_window_in_days = var.secret_recovery_window_days
}
