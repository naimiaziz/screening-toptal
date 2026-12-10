output "foundation" {
  value = module.foundation
}

output "domain" {
  description = "Public domain of the environment (config of this layer), read by the layers above."
  value       = local.domain
}
