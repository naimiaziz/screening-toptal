output "monitoring" {
  value = module.monitoring
}

output "dashboard_url" {
  value = module.monitoring.dashboard_url
}
