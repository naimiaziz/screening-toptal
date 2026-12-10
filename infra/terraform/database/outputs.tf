output "database" {
  value = module.database
}

output "backup" {
  value = module.backup
}

output "db_identifier" {
  value = module.database.identifier
}
