output "dumps_bucket" {
  value = aws_s3_bucket.dumps.id
}

output "dumps_bucket_arn" {
  value = aws_s3_bucket.dumps.arn
}

output "dumps_dr_bucket" {
  value = var.enable_dr_copy ? aws_s3_bucket.dumps_dr[0].id : null
}

output "vault_name" {
  value = aws_backup_vault.primary.name
}

output "dr_vault_name" {
  value = var.enable_dr_copy ? aws_backup_vault.dr[0].name : null
}
