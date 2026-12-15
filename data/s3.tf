resource "aws_s3_bucket" "photos" {
  bucket = var.photo_bucket_name

  # Keep this false so an accidental destroy cannot silently delete photos.
  force_destroy = false

  tags = {
    Name    = var.photo_bucket_name
    Purpose = "Temporary photo uploads"
  }
}

resource "aws_s3_bucket_public_access_block" "photos" {
  bucket = aws_s3_bucket.photos.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "photos" {
  bucket = aws_s3_bucket.photos.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }

    bucket_key_enabled = false
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id

  rule {
    id     = "expire-temporary-photos"
    status = "Enabled"

    filter {
      prefix = var.photo_object_prefix
    }

    expiration {
      days = var.photo_expiration_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

resource "aws_s3_bucket_cors_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id

  cors_rule {
    id = "allow-presigned-photo-uploads"

    allowed_methods = [
      "POST"
    ]

    allowed_origins = var.allowed_cors_origins

    allowed_headers = [
      "*"
    ]

    expose_headers = [
      "ETag"
    ]

    max_age_seconds = 300
  }
}

data "aws_iam_policy_document" "photo_bucket" {
  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type = "*"

      identifiers = [
        "*"
      ]
    }

    actions = [
      "s3:*"
    ]

    resources = [
      aws_s3_bucket.photos.arn,
      "${aws_s3_bucket.photos.arn}/*"
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"

      values = [
        "false"
      ]
    }
  }
}

resource "aws_s3_bucket_policy" "photos" {
  bucket = aws_s3_bucket.photos.id
  policy = data.aws_iam_policy_document.photo_bucket.json

  depends_on = [
    aws_s3_bucket_public_access_block.photos
  ]
}