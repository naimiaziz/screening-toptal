# Bootstrap: the small amount of infrastructure that must exist *before* the
# pipeline can run. Applied once by a human with admin rights (local state is
# fine: it contains no secrets; afterwards you may migrate it into the bucket
# it creates). Everything else is created by the pipeline through short-lived
# OIDC credentials - no long-lived AWS keys exist anywhere.
#
#   - S3 bucket for Terraform state (KMS, versioned, native locking)
#   - S3 bucket for release artifacts (built once, promoted staging -> production)
#   - ECR repositories for the container images (immutable tags, scanned on push)
#   - GitHub OIDC identity provider + four least-privilege roles

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
  partition  = data.aws_partition.current.partition
  repo       = var.github_repo
  # OIDC "sub" prefixes this repository may present: the legacy owner/name form and, when
  # the ids are known, GitHub's immutable form owner@<id>/name@<id>. Both are exact matches.
  repo_subjects = compact([
    "repo:${var.github_repo}",
    var.github_owner_id != "" && var.github_repo_id != "" ? format("repo:%s@%s/%s@%s",
    split("/", var.github_repo)[0], var.github_owner_id, split("/", var.github_repo)[1], var.github_repo_id) : "",
  ])
  oidc_arn = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn
  regions  = compact(distinct([local.region, "us-east-1", var.dr_region]))
}

# ---------------------------------------------------------------------------
# Terraform state
# ---------------------------------------------------------------------------
resource "aws_kms_key" "state" {
  description             = "Encrypts Terraform state (contains generated secrets)"
  enable_key_rotation     = true
  deletion_window_in_days = 30
}

resource "aws_kms_alias" "state" {
  name          = "alias/conduit-tfstate"
  target_key_id = aws_kms_key.state.key_id
}

resource "aws_s3_bucket" "state" {
  bucket = "conduit-tfstate-${local.account_id}"
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    bucket_key_enabled = true
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.state.arn
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 180
    }
  }
  depends_on = [aws_s3_bucket_versioning.state]
}

data "aws_iam_policy_document" "state_bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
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

resource "aws_s3_bucket_policy" "state" {
  bucket     = aws_s3_bucket.state.id
  policy     = data.aws_iam_policy_document.state_bucket.json
  depends_on = [aws_s3_bucket_public_access_block.state]
}

# ---------------------------------------------------------------------------
# Release artifacts (shared across environments: build once, deploy many)
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "artifacts" {
  bucket = "conduit-artifacts-${local.account_id}"
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  rule {
    id     = "expire-releases"
    status = "Enabled"
    filter {
      prefix = "releases/"
    }
    expiration {
      days = var.release_retention_days
    }
  }

  rule {
    id     = "expire-noncurrent"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }
  depends_on = [aws_s3_bucket_versioning.artifacts]
}

data "aws_iam_policy_document" "artifacts_bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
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

resource "aws_s3_bucket_policy" "artifacts" {
  bucket     = aws_s3_bucket.artifacts.id
  policy     = data.aws_iam_policy_document.artifacts_bucket.json
  depends_on = [aws_s3_bucket_public_access_block.artifacts]
}

# ---------------------------------------------------------------------------
# Container registries (shared across environments: build once, promote the digest)
# ---------------------------------------------------------------------------
resource "aws_ecr_repository" "this" {
  for_each             = toset(var.ecr_repositories)
  name                 = "conduit/${each.key}"
  image_tag_mutability = "IMMUTABLE" # a tag (= git sha) always means the same bytes

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each   = aws_ecr_repository.this
  repository = each.value.name
  policy = jsonencode({
    # An image matched by a higher-priority rule is never expired by a lower one, so rule 1
    # protects every version (vX.Y.Z) forever: production deploys and rollbacks use them.
    rules = [
      {
        rulePriority = 1
        description  = "Keep every version image (tagged v*)"
        selection    = { tagStatus = "tagged", tagPrefixList = ["v"], countType = "imageCountMoreThan", countNumber = 9999 }
        action       = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Drop untagged layers/manifests after a day"
        selection    = { tagStatus = "untagged", countType = "sinceImagePushed", countUnit = "days", countNumber = 1 }
        action       = { type = "expire" }
      },
      {
        rulePriority = 3
        description  = "Keep the newest branch/main builds (staging rollback window)"
        selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = var.ecr_keep_images }
        action       = { type = "expire" }
      },
    ]
  })
}

# ---------------------------------------------------------------------------
# GitHub OIDC: the pipeline authenticates with short-lived tokens
# ---------------------------------------------------------------------------
resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 0 : 1
  url   = "https://token.actions.githubusercontent.com"
}

# trust policy factory: which workflow contexts may assume which role
data "aws_iam_policy_document" "trust" {
  for_each = {
    # read-only plans: pull requests and pushes to any branch of THIS repo
    plan = flatten([for r in local.repo_subjects : ["${r}:pull_request", "${r}:ref:refs/heads/*"]])
    # any branch of THIS repo may publish images (CI pushes them after the tests pass), and
    # version tags (release.yml adds the vX.Y.Z image tag); fork pull requests never match
    # (their token subject is ":pull_request")
    build      = flatten([for r in local.repo_subjects : ["${r}:ref:refs/heads/*", "${r}:ref:refs/tags/v*"]])
    staging    = [for r in local.repo_subjects : "${r}:environment:staging"]
    production = [for r in local.repo_subjects : "${r}:environment:production"]
  }

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringLike" # exact values still match exactly; only "build" uses a wildcard
      variable = "token.actions.githubusercontent.com:sub"
      values   = each.value
    }
  }
}

# --- plan (pull requests): read-only ----------------------------------------
resource "aws_iam_role" "plan" {
  name                 = "conduit-gha-plan"
  assume_role_policy   = data.aws_iam_policy_document.trust["plan"].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "plan_readonly" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "plan_state" {
  # A plan refreshes the secrets Terraform manages (JWT, app DB password). ReadOnlyAccess does
  # not cover secret values; the same values are already in the state this role can read.
  statement {
    sid       = "ReadManagedSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:${local.partition}:secretsmanager:*:${local.account_id}:secret:conduit/*"]
  }
  statement {
    sid       = "DecryptSecretsViaSecretsManager"
    actions   = ["kms:Decrypt"]
    resources = ["*"]
    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values   = ["secretsmanager.*.amazonaws.com"]
    }
  }
  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
  }
  statement {
    sid       = "DecryptState"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.state.arn]
  }
}

resource "aws_iam_role_policy" "plan_state" {
  name   = "read-state"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan_state.json
}

# --- build (main branch): container images + frontend artifacts ----------------
resource "aws_iam_role" "build" {
  name                 = "conduit-gha-build"
  assume_role_policy   = data.aws_iam_policy_document.trust["build"].json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "build" {
  statement {
    sid       = "PublishArtifacts"
    actions   = ["s3:PutObject", "s3:GetObject", "s3:ListBucket"]
    resources = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
  }

  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "PushImages"
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload",
      "ecr:DescribeImages", "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload",
      "ecr:PutImage", "ecr:UploadLayerPart",
    ]
    resources = [for r in aws_ecr_repository.this : r.arn]
  }
}

resource "aws_iam_role_policy" "build" {
  name   = "build-and-push"
  role   = aws_iam_role.build.id
  policy = data.aws_iam_policy_document.build.json
}

# --- staging / production deploy ------------------------------------------------
resource "aws_iam_role" "deploy" {
  for_each             = toset(["staging", "production"])
  name                 = "conduit-gha-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.trust[each.key].json
  max_session_duration = 7200
}

data "aws_iam_policy_document" "deploy" {
  for_each = toset(["staging", "production"])

  # --- Terraform state: each environment can only touch its own state file ---
  statement {
    sid     = "StateObjects"
    actions = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = [
      "${aws_s3_bucket.state.arn}/envs/${each.key}/*",
    ]
  }
  statement {
    sid       = "StateBucket"
    actions   = ["s3:ListBucket", "s3:GetBucketVersioning"]
    resources = [aws_s3_bucket.state.arn]
  }
  statement {
    sid       = "StateKey"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
    resources = [aws_kms_key.state.arn]
  }

  # --- artifacts: read releases, own the perf baselines of this environment --
  statement {
    sid       = "ReadReleases"
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
  }
  statement {
    sid       = "WritePerfBaselines"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.artifacts.arn}/perf/${each.key}/*"]
  }

  # --- services Terraform manages (broad actions, bounded by region) ---------
  statement {
    sid = "ManagePlatformServices"
    actions = [
      "ec2:*", "ecs:*", "elasticloadbalancing:*", "rds:*", "cloudfront:*",
      "wafv2:*", "acm:*", "route53:*", "logs:*", "cloudwatch:*", "sns:*", "kms:*",
      "backup:*", "backup-storage:*", "events:*", "scheduler:*", "application-autoscaling:*", "tag:*",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = local.regions
    }
  }

  # Secrets: only this environment's secrets (conduit/<env>/...).
  statement {
    sid       = "ManageEnvironmentSecrets"
    actions   = ["secretsmanager:*"]
    resources = ["arn:${local.partition}:secretsmanager:*:${local.account_id}:secret:conduit/${each.key}/*"]
  }

  # RDS-managed master password (manage_master_user_password): RDS creates, rotates and
  # deletes the secret "rds!db-<id>" with the caller's permissions, so the deploy role
  # needs them on that name pattern (the name is chosen by AWS, not by us).
  statement {
    sid = "RdsManagedMasterSecret"
    actions = [
      "secretsmanager:CreateSecret", "secretsmanager:DeleteSecret", "secretsmanager:DescribeSecret",
      "secretsmanager:PutSecretValue", "secretsmanager:UpdateSecret", "secretsmanager:RotateSecret",
      "secretsmanager:TagResource", "secretsmanager:UntagResource",
    ]
    resources = ["arn:${local.partition}:secretsmanager:*:${local.account_id}:secret:rds!*"]
  }

  # SSM: this environment's parameters (release bookkeeping, saved capacity, task network).
  statement {
    sid = "ManageEnvironmentParameters"
    actions = [
      "ssm:PutParameter", "ssm:GetParameter", "ssm:GetParameters", "ssm:DeleteParameter",
      "ssm:AddTagsToResource", "ssm:RemoveTagsFromResource", "ssm:ListTagsForResource",
    ]
    resources = ["arn:${local.partition}:ssm:*:${local.account_id}:parameter/conduit/${each.key}/*"]
  }
  statement {
    sid       = "SsmDescribe"
    actions   = ["ssm:DescribeParameters"]
    resources = ["*"]
  }

  # Images: resolve a release tag to its digest (deploys pin digests, never tags).
  statement {
    sid       = "ReadImages"
    actions   = ["ecr:DescribeImages", "ecr:BatchGetImage", "ecr:DescribeRepositories"]
    resources = [for r in aws_ecr_repository.this : r.arn]
  }

  # Defence in depth: whatever the allows above grant, never touch resources
  # tagged for the *other* environment (default_tags puts Environment on everything).
  statement {
    sid    = "DenyOtherEnvironment"
    effect = "Deny"
    actions = [
      "ec2:*", "ecs:*", "elasticloadbalancing:*", "rds:*", "kms:*", "backup:*", "scheduler:*",
      "sns:*", "cloudwatch:*", "logs:*", "secretsmanager:*", "ssm:*", "wafv2:*", "cloudfront:*",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Environment"
      values   = [each.key == "staging" ? "production" : "staging"]
    }
  }

  # Route53 and CloudFront are global (always evaluated in us-east-1); S3/IAM are
  # handled separately below.
  statement {
    sid       = "ManageEnvironmentBuckets"
    actions   = ["s3:*"]
    resources = ["arn:${local.partition}:s3:::conduit-${each.key}-*", "arn:${local.partition}:s3:::conduit-${each.key}-*/*"]
  }
  statement {
    sid       = "S3Misc"
    actions   = ["s3:GetBucketLocation", "s3:ListAllMyBuckets"]
    resources = ["*"]
  }

  # --- IAM: only roles/policies of THIS environment ----------------------------
  statement {
    sid = "ManageEnvironmentIam"
    actions = [
      "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:UpdateRole", "iam:TagRole", "iam:UntagRole",
      "iam:UpdateAssumeRolePolicy", "iam:PutRolePolicy", "iam:GetRolePolicy", "iam:DeleteRolePolicy",
      "iam:AttachRolePolicy", "iam:DetachRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      # ListInstanceProfilesForRole: the provider calls it before deleting any role
      "iam:ListInstanceProfilesForRole", "iam:CreatePolicy", "iam:DeletePolicy", "iam:GetPolicy",
      "iam:GetPolicyVersion", "iam:ListPolicyVersions", "iam:CreatePolicyVersion", "iam:DeletePolicyVersion",
      "iam:PassRole",
    ]
    resources = [
      "arn:${local.partition}:iam::${local.account_id}:role/conduit-${each.key}-*",
      "arn:${local.partition}:iam::${local.account_id}:policy/conduit-${each.key}-*",
    ]
  }
  statement {
    sid       = "ServiceLinkedRoles"
    actions   = ["iam:CreateServiceLinkedRole", "iam:GetRole", "iam:ListRoles"]
    resources = ["arn:${local.partition}:iam::${local.account_id}:role/aws-service-role/*"]
  }
  statement {
    sid       = "ReadManagedPolicies"
    actions   = ["iam:GetPolicy", "iam:GetPolicyVersion"]
    resources = ["arn:${local.partition}:iam::aws:policy/*"]
  }
}

resource "aws_iam_policy" "deploy" {
  for_each = toset(["staging", "production"])
  name     = "conduit-gha-${each.key}-deploy"
  policy   = data.aws_iam_policy_document.deploy[each.key].json
}

resource "aws_iam_role_policy_attachment" "deploy" {
  for_each   = toset(["staging", "production"])
  role       = aws_iam_role.deploy[each.key].name
  policy_arn = aws_iam_policy.deploy[each.key].arn
}
