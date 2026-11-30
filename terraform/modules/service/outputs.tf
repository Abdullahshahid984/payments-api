output "alb_dns_name" {
  value = aws_lb.this.dns_name
}

output "alb_arn_suffix" {
  value = aws_lb.this.arn_suffix
}

output "target_group_arn_suffix" {
  value = aws_lb_target_group.app.arn_suffix
}

output "cluster_name" {
  value = aws_ecs_cluster.this.name
}

output "service_name" {
  value = aws_ecs_service.app.name
}

output "task_role_arn" {
  value = aws_iam_role.task.arn
}

output "secret_name" {
  value = aws_secretsmanager_secret.provider_api_key.name
}

output "url" {
  value = var.domain_name != null ? "https://${var.domain_name}" : "https://${aws_lb.this.dns_name}"
}
