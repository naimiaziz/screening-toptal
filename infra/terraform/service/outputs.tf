output "release_sha" {
  value = var.release_sha
}

output "api_image" {
  value = var.api_image
}

output "tools_image" {
  value = var.tools_image
}

output "api_task_definition" {
  value = aws_ecs_task_definition.api.arn
}

output "tools_task_definitions" {
  value = { for k, td in aws_ecs_task_definition.tools : k => td.arn }
}

output "service_name" {
  value = var.api_enabled ? aws_ecs_service.api[0].name : null
}
