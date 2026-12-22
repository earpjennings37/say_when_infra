# =============================================================================
# say-when app: photo upload signing (Fall #5)
#
# The app never receives the photo. It hands the phone a short-lived
# presigned POST, and the phone uploads straight to S3. To sign that POST,
# the app's own AWS credentials must be allowed to do that upload.
#
# Read top to bottom:
#   0. Inputs           - which pod, which bucket, which prefix
#   1. Trust policy     - who may assume the role?
#   2. IAM role         - the identity itself
#   3. Permissions      - what may the role do?
#   4. Attach           - put the permissions on the role
#   5. Association      - connect the role to the app's service account
#
# Sources:
# https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html
# https://docs.aws.amazon.com/AmazonS3/latest/API/sigv4-HTTPPOSTConstructPolicy.html
# https://boto3.amazonaws.com/v1/documentation/api/latest/guide/s3-presigned-urls.html
# =============================================================================


# =============================================================================
# 0. INPUTS
#
# Answers:
# "Which pod gets the role, and which bucket and prefix can it write to?"
#
# The namespace and service account must match say_when_git_ops:
#   apps/say-when-app/serviceaccount.yaml  ->  name: say-when-app
#
# The bucket lives in the say_when_data workspace (separate state).
# Look it up by name, don't own it (same pattern as the DNS zone).
# If the bucket doesn't exist, the plan fails here, early and clearly.
# =============================================================================

locals {
  say_when_namespace       = "say-when"
  say_when_service_account = "say-when-app"
  photo_object_prefix      = "photos/"
}

data "aws_s3_bucket" "photos" {
  provider = aws.east
  bucket   = var.photo_bucket_name
}


# =============================================================================
# 1. TRUST POLICY
#
# Answers:
# "Who is allowed to assume this role?"
#
# Only the EKS Pod Identity service. Which pod actually gets the role is
# decided later by the association in section 5, not here.
#
# sts:TagSession is required: Pod Identity tags each session with the
# cluster, namespace and service account.
# =============================================================================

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


# =============================================================================
# 2. IAM ROLE
#
# Creates the role and installs the trust policy above.
#
# At this point, Pod Identity can assume the role, but the role can't do
# anything yet.
# =============================================================================

resource "aws_iam_role" "say_when_app" {
  provider = aws.east

  name               = "say-when-app-pod-identity-role"
  assume_role_policy = data.aws_iam_policy_document.say_when_app_pod_identity_assume.json

  tags = {
    Name      = "say-when-app-pod-identity-role"
    ManagedBy = "Terraform"
  }
}


# =============================================================================
# 3. PERMISSIONS POLICY
#
# Answers:
# "What can the role do after the app assumes it?"
#
# Exactly one thing: put objects under photos/ in the photo bucket.
#   - No GetObject:    the app never reads photos
#   - No DeleteObject: the 30-day lifecycle rule cleans up
#   - No ListBucket:   the app never browses
#   - No KMS:          the bucket uses SSE-S3 (AES256), so S3 owns the keys
#
# A presigned POST is this permission, signed in advance for one upload.
# The phone can do no more than the signer is allowed to do.
# =============================================================================

data "aws_iam_policy_document" "say_when_app_photos" {
  provider = aws.east

  statement {
    sid       = "UploadPhotosOnly"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${data.aws_s3_bucket.photos.arn}/${local.photo_object_prefix}*"]
  }
}


# =============================================================================
# 4. ATTACH PERMISSIONS TO THE ROLE
#
# Connects the permissions policy above to the IAM role.
#
# Terraform knows the role must exist first because this block references:
# aws_iam_role.say_when_app.id
# =============================================================================

resource "aws_iam_role_policy" "say_when_app_photos" {
  provider = aws.east

  name   = "s3-put-photos-only"
  role   = aws_iam_role.say_when_app.id
  policy = data.aws_iam_policy_document.say_when_app_photos.json
}


# =============================================================================
# 5. POD IDENTITY ASSOCIATION
#
# Answers:
# "Which pod gets this role?"
#
# Any pod in namespace say-when running as service account say-when-app.
# The Pod Identity agent (a DaemonSet on every node) reads this association
# and hands those pods short-lived credentials for the role.
#
# depends_on:
#   - the agent add-on, which serves the credentials
#   - the permissions, so the pod never gets a role that can't do anything yet
# =============================================================================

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

# =============================================================================
# 6. READ ONE VERDICT (Fall #6)
#
# Answers:
# "What else may the app do?"
#
# GetItem on the verdicts table, so the upload page can show PASS / FAIL.
# Read-only and one item at a time: no Query, Scan, PutItem or DeleteItem.
# Its own inline policy, so s3-put-photos-only keeps meaning exactly that.
# The table lookup is in checker-photos.tf.
# =============================================================================

data "aws_iam_policy_document" "say_when_app_verdicts" {
  provider = aws.east

  statement {
    sid       = "ReadOneVerdict"
    effect    = "Allow"
    actions   = ["dynamodb:GetItem"]
    resources = [data.aws_dynamodb_table.chore_results.arn]
  }
}

resource "aws_iam_role_policy" "say_when_app_verdicts" {
  provider = aws.east

  name   = "dynamodb-get-verdicts"
  role   = aws_iam_role.say_when_app.id
  policy = data.aws_iam_policy_document.say_when_app_verdicts.json
}