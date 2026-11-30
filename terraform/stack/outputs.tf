output "url" {
  value = module.service.url
}

output "alb_dns_name" {
  value = module.service.alb_dns_name
}

output "table_name" {
  value = module.database.table_name
}

output "cluster_name" {
  value = module.service.cluster_name
}

output "service_name" {
  value = module.service.service_name
}

output "secret_name" {
  value = module.service.secret_name
}

output "alarm_topic_arn" {
  value = module.alarms.topic_arn
}
