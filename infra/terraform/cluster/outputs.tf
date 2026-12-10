output "compute" {
  value = module.compute
}

output "origin_verify" {
  description = "Read by the entrypoint layer (CloudFront custom header)."
  value       = random_password.origin_verify.result
  sensitive   = true
}

output "service_inputs" {
  description = "Read by infra/terraform/service (the per-release stack)."
  value       = module.compute.service_inputs
}

output "alb_dns_name" {
  value = module.compute.alb_dns_name
}

output "ecs_cluster_name" {
  value = module.compute.cluster_name
}

output "ecs_service_name" {
  value = module.compute.service_name
}

output "settings" {
  description = "Settings of this layer the operations layer alarms on."
  value = {
    api_min_tasks      = local.cfg.api_min_tasks
    container_insights = local.cfg.container_insights
  }
}
