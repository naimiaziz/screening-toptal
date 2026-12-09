output "dumps_bucket" {
  value = aws_s3_bucket.dumps.id
}

output "dumps_bucket_arn" {
  value = aws_s3_bucket.dumps.arn
}

output "dumps_dr_bucket" {
  value = aws_s3_bucket.dumps_dr.id
}

output "vault_name" {
  value = aws_backup_vault.primary.name
}

output "dr_vault_name" {
  value = aws_backup_vault.dr.name
}
