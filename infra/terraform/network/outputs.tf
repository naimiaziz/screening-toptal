output "network" {
  value = module.network
}

output "nat_public_ips" {
  value = module.network.nat_public_ips
}
