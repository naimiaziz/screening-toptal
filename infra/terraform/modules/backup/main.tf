# Backups - defence in depth for the only mutable state (PostgreSQL):
#
#   1. RDS automated backups + PITR (35 days)               -> modules/database
#   2. AWS Backup daily snapshot (35 d) + monthly (1 y),
#      copied to a vault in a second region (enable_dr_copy) -> this module
#   3. Daily logical dump (pg_dump) written to a versioned,
#      KMS-encrypted bucket, replicated cross-region when
#      enable_dr_copy is true                                -> this module +
#      ops/scripts/backup/db-backup.sh (scheduled Fargate task, tools image)
#   4. Weekly automated restore test with metrics + alarms   -> ops/scripts/backup/verify-backup.sh
#
# Everything else is immutable (container images, release artifacts, SPA bucket is rebuilt
# from git) or log data with its own lifecycle - nothing else needs a backup.

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  # Cross-region copies are optional: some accounts (e.g. AWS Free plan accounts
  # locked to a home region) cannot use a second region.
  dr_count = var.enable_dr_copy ? 1 : 0
}

# ---------------------------------------------------------------------------
# DR region key + vault
# ---------------------------------------------------------------------------
resource "aws_kms_key" "dr" {
  count = local.dr_count

  provider                = aws.dr
  description             = "${var.name} disaster-recovery key (backups, dump replicas)"
  enable_key_rotation     = true
  deletion_window_in_days = 30
}

resource "aws_kms_alias" "dr" {
  count = local.dr_count

  provider      = aws.dr
  name          = "alias/${var.name}-dr"
  target_key_id = aws_kms_key.dr[0].key_id
}

resource "aws_backup_vault" "primary" {
  name        = "${var.name}-vault"
  kms_key_arn = var.kms_key_arn
  # ephemeral environments (staging): deleted with their recovery points on destroy
  force_destroy = var.force_destroy
}

resource "aws_backup_vault" "dr" {
  count = local.dr_count

  provider    = aws.dr
  name        = "${var.name}-vault-dr"
  kms_key_arn = aws_kms_key.dr[0].arn
  # ephemeral environments (staging): deleted with their recovery points on destroy
  force_destroy = var.force_destroy
}

# Optional WORM protection against ransomware / malicious deletion. Without
# changeable_for_days this is governance mode (privileged users can still lift it).
resource "aws_backup_vault_lock_configuration" "primary" {
  count              = var.enable_vault_lock ? 1 : 0
  backup_vault_name  = aws_backup_vault.primary.name
  min_retention_days = 7
}

resource "aws_backup_vault_notifications" "primary" {
  backup_vault_name   = aws_backup_vault.primary.name
  sns_topic_arn       = var.alerts_topic_arn
  backup_vault_events = ["BACKUP_JOB_FAILED", "BACKUP_JOB_EXPIRED", "COPY_JOB_FAILED", "RESTORE_JOB_FAILED"]
}

data "aws_iam_policy_document" "backup_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["backup.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "backup" {
  name               = "${var.name}-aws-backup"
  assume_role_policy = data.aws_iam_policy_document.backup_assume.json
}

resource "aws_iam_role_policy_attachment" "backup" {
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup"
}

resource "aws_iam_role_policy_attachment" "restore" {
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores"
}

resource "aws_backup_plan" "this" {
  name = "${var.name}-daily"

  rule {
    rule_name         = "daily"
    target_vault_name = aws_backup_vault.primary.name
    schedule          = "cron(0 3 * * ? *)"
    start_window      = 60
    completion_window = 240
    lifecycle {
      delete_after = var.daily_retention_days
    }
    dynamic "copy_action" {
      for_each = var.enable_dr_copy ? [1] : []
      content {
        destination_vault_arn = aws_backup_vault.dr[0].arn
        lifecycle {
          delete_after = var.daily_retention_days
        }
      }
    }
  }

  rule {
    rule_name         = "monthly"
    target_vault_name = aws_backup_vault.primary.name
    schedule          = "cron(0 4 1 * ? *)"
    start_window      = 60
    completion_window = 480
    lifecycle {
      delete_after = var.monthly_retention_days
    }
    dynamic "copy_action" {
      for_each = var.enable_dr_copy ? [1] : []
      content {
        destination_vault_arn = aws_backup_vault.dr[0].arn
        lifecycle {
          delete_after = var.monthly_retention_days
        }
      }
    }
  }
}

resource "aws_backup_selection" "database" {
  name         = "${var.name}-database"
  plan_id      = aws_backup_plan.this.id
  iam_role_arn = aws_iam_role.backup.arn
  resources    = [var.db_arn]
}

# ---------------------------------------------------------------------------
# Logical dumps bucket (+ cross-region replica)
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "dumps" {
  bucket        = "${var.name}-db-dumps-${local.account_id}"
  force_destroy = var.force_destroy
}

resource "aws_s3_bucket_public_access_block" "dumps" {
  bucket                  = aws_s3_bucket.dumps.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "dumps" {
  bucket = aws_s3_bucket.dumps.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "dumps" {
  bucket = aws_s3_bucket.dumps.id
  rule {
    bucket_key_enabled = true
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "dumps" {
  bucket = aws_s3_bucket.dumps.id

  rule {
    id     = "retain-then-expire"
    status = "Enabled"
    filter {}
    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }
    expiration {
      days = var.dump_retention_days
    }
    noncurrent_version_expiration {
      noncurrent_days = 35
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.dumps]
}

data "aws_iam_policy_document" "dumps" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.dumps.arn, "${aws_s3_bucket.dumps.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "dumps" {
  bucket     = aws_s3_bucket.dumps.id
  policy     = data.aws_iam_policy_document.dumps.json
  depends_on = [aws_s3_bucket_public_access_block.dumps]
}

resource "aws_s3_bucket" "dumps_dr" {
  count = local.dr_count

  provider      = aws.dr
  bucket        = "${var.name}-db-dumps-dr-${local.account_id}"
  force_destroy = var.force_destroy
}

resource "aws_s3_bucket_public_access_block" "dumps_dr" {
  count = local.dr_count

  provider                = aws.dr
  bucket                  = aws_s3_bucket.dumps_dr[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "dumps_dr" {
  count = local.dr_count

  provider = aws.dr
  bucket   = aws_s3_bucket.dumps_dr[0].id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "dumps_dr" {
  count = local.dr_count

  provider = aws.dr
  bucket   = aws_s3_bucket.dumps_dr[0].id
  rule {
    bucket_key_enabled = true
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.dr[0].arn
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "dumps_dr" {
  count = local.dr_count

  provider = aws.dr
  bucket   = aws_s3_bucket.dumps_dr[0].id
  rule {
    id     = "retain-then-expire"
    status = "Enabled"
    filter {}
    expiration {
      days = var.dump_retention_days
    }
    noncurrent_version_expiration {
      noncurrent_days = 35
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
  depends_on = [aws_s3_bucket_versioning.dumps_dr]
}

data "aws_iam_policy_document" "replication_assume" {
  count = local.dr_count

  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["s3.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "replication" {
  count = local.dr_count

  statement {
    actions   = ["s3:GetReplicationConfiguration", "s3:ListBucket"]
    resources = [aws_s3_bucket.dumps.arn]
  }
  statement {
    actions = [
      "s3:GetObjectVersionForReplication", "s3:GetObjectVersionAcl",
      "s3:GetObjectVersionTagging",
    ]
    resources = ["${aws_s3_bucket.dumps.arn}/*"]
  }
  statement {
    actions   = ["s3:ReplicateObject", "s3:ReplicateDelete", "s3:ReplicateTags"]
    resources = ["${aws_s3_bucket.dumps_dr[0].arn}/*"]
  }
  statement {
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
  }
  statement {
    actions   = ["kms:Encrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.dr[0].arn]
  }
}

resource "aws_iam_role" "replication" {
  count = local.dr_count

  name               = "${var.name}-dumps-replication"
  assume_role_policy = data.aws_iam_policy_document.replication_assume[0].json
}

resource "aws_iam_role_policy" "replication" {
  count = local.dr_count

  name   = "replicate-dumps"
  role   = aws_iam_role.replication[0].id
  policy = data.aws_iam_policy_document.replication[0].json
}

resource "aws_s3_bucket_replication_configuration" "dumps" {
  count = local.dr_count

  bucket = aws_s3_bucket.dumps.id
  role   = aws_iam_role.replication[0].arn

  rule {
    id     = "dumps-to-dr"
    status = "Enabled"
    filter {}

    delete_marker_replication {
      status = "Disabled"
    }

    source_selection_criteria {
      sse_kms_encrypted_objects {
        status = "Enabled"
      }
    }

    destination {
      bucket        = aws_s3_bucket.dumps_dr[0].arn
      storage_class = "STANDARD_IA"
      encryption_configuration {
        replica_kms_key_id = aws_kms_key.dr[0].arn
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.dumps, aws_s3_bucket_versioning.dumps_dr]
}
