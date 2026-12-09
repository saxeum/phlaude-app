# Bootstrap: the Terraform state bucket for this project.
#
# This module is intentionally tiny and is applied ONCE, by hand, with local
# state. It creates the bucket that every other module's backend points at.
# The bucket must exist before `terraform init` can use it, so it cannot live
# in the main stack (chicken and egg).
#
#   cd terraform/bootstrap
#   terraform init && terraform apply
#
# Native S3 locking (`use_lockfile = true` in ../versions.tf) needs no DynamoDB
# table, so that is all this creates.

data "aws_caller_identity" "current" {}

locals {
  # Globally unique; includes the account id.
  bucket_name = "${var.project}-tfstate-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket" "state" {
  bucket = local.bucket_name

  tags = { Name = local.bucket_name }
}

# Keep every state revision: state is the recovery record, and a bad apply or a
# bad migration is usually fixed by reading an older version.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

# State can contain secrets in cleartext; never let it be public.
resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Terraform's S3 backend owns every object under the bucket; the ACLs the
# console or older tooling would set are disabled in favour of bucket owner.
resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Old state versions are cheap to keep for a while, but not forever.
resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-noncurrent"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 90
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}
