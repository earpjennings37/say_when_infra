# ============================================================
# say-when app: photo upload signing (Fall #5)
#
# The app never receives the photo. It hands the phone a short-lived
# presigned POST, and the phone uploads straight to S3. To sign that
# POST, the app's own credentials must be allowed to do the upload.
#
# So the app may ONLY put objects under photos/ in the photo bucket.
# No reads, no deletes, no listing, no other buckets.
#
# The bucket lives in the say_when_data workspace (separate state):
# look it up, don't own it.
#
# Sources:
# https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html
# https://docs.aws.amazon.com/AmazonS3/latest/API/sigv4-HTTPPOSTConstructPolicy.html
# https://boto3.amazonaws.com/v1/documentation/api/latest/guide/s3-presigned-urls.html
# ============================================================

locals {
  say_when_namespace       = "say-when"
  say_when_service_account = "say-when-app"
  photo_object_prefix      = "photos/"
}

data "aws_s3_bucket" "photos" {
  provider = aws.east
  bucket   = var.photo_bucket_name
}

data "aws_iam_policy_document" "say_when_app_pod_identity_assume" {
  provider = aws.east

  statement {
    sid     = "AllowEksPodIdentity"
    effect  = "Allow"
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "say_when_app_photos" {
  provider = aws.east

  statement {
    sid       = "UploadPhotosOnly"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${data.aws_s3_bucket.photos.arn}/${local.photo_object_prefix}*"]
  }
}

resource "aws_iam_role" "say_when_app" {
  provider = aws.east

  name               = "say-when-app-pod-identity-role"
  assume_role_policy = data.aws_iam_policy_document.say_when_app_pod_identity_assume.json

  tags = {
    Name      = "say-when-app-pod-identity-role"
    ManagedBy = "Terraform"
  }
}

resource "aws_iam_role_policy" "say_when_app_photos" {
  provider = aws.east

  name   = "s3-put-photos-only"
  role   = aws_iam_role.say_when_app.id
  policy = data.aws_iam_policy_document.say_when_app_photos.json
}

resource "aws_eks_pod_identity_association" "say_when_app" {
  provider = aws.east

  cluster_name    = module.eks_east.cluster_name
  namespace       = local.say_when_namespace
  service_account = local.say_when_service_account
  role_arn        = aws_iam_role.say_when_app.arn

  depends_on = [
    aws_eks_addon.pod_identity_agent_east,
    aws_iam_role_policy.say_when_app_photos
  ]
}