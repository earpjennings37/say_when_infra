# =============================================================================
# say-when checker: judge each photo (Fall #6)
#
# The checker reads one S3 event from SQS, asks Rekognition what's in the
# photo, judges it against chores.yaml and writes PASS / FAIL to DynamoDB.
#
# Rekognition reads the photo straight from S3 using the CHECKER's
# credentials, so the photo never passes through the pod. That's why the
# checker needs s3:GetObject even though it never downloads anything.
#
# Read top to bottom:
#   0. Inputs           - which pod, which queue, which table
#   1. Trust policy     - who may assume the role?
#   2. IAM role         - the identity itself
#   3. Permissions      - what may the role do?
#   4. Attach           - put the permissions on the role
#   5. Association      - connect the role to the checker's service account
#
# Sources:
# https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html
# https://docs.aws.amazon.com/rekognition/latest/APIReference/API_DetectLabels.html
# https://docs.aws.amazon.com/rekognition/latest/dg/security_iam_service-with-iam.html
# =============================================================================


# =============================================================================
# 0. INPUTS
#
# Answers:
# "Which pod gets the role, and which queue and table does it use?"
#
# The service account must match say_when_git_ops:
#   apps/say-when-app/checker-serviceaccount.yaml  ->  name: say-when-checker
#
# The queue and table live in the say_when_data workspace. Look them up by
# name, don't own them (same pattern as the photo bucket in app-photos.tf).
# The bucket lookup and namespace come from app-photos.tf.
# =============================================================================

locals {
  checker_service_account = "say-when-checker"
}

data "aws_sqs_queue" "photo_events" {
  provider = aws.east
  name     = var.photo_events_queue_name
}

data "aws_dynamodb_table" "chore_results" {
  provider = aws.east
  name     = var.results_table_name
}


# =============================================================================
# 1. TRUST POLICY
#
# Same trust as the app's role: only the EKS Pod Identity service.
# Which pod gets the role is decided by the association in section 5.
# =============================================================================

data "aws_iam_policy_document" "say_when_checker_pod_identity_assume" {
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
# =============================================================================

resource "aws_iam_role" "say_when_checker" {
  provider = aws.east

  name               = "say-when-checker-pod-identity-role"
  assume_role_policy = data.aws_iam_policy_document.say_when_checker_pod_identity_assume.json

  tags = {
    Name      = "say-when-checker-pod-identity-role"
    ManagedBy = "Terraform"
  }
}


# =============================================================================
# 3. PERMISSIONS POLICY
#
# Answers:
# "What can the checker do?"
#
#   - Take events off ONE queue (receive, delete when done, extend while busy)
#   - Ask Rekognition for labels (DetectLabels has no resource-level scoping)
#   - Read photos under photos/ (for Rekognition, on the checker's behalf)
#   - Write verdicts to ONE table
#
# Not allowed: PutObject or DeleteObject on photos, SendMessage, reading
# or deleting verdicts. The queue URL comes in as an env var, so no
# GetQueueUrl either.
# =============================================================================

data "aws_iam_policy_document" "say_when_checker" {
  provider = aws.east

  statement {
    sid    = "ConsumePhotoEvents"
    effect = "Allow"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:ChangeMessageVisibility",
    ]
    resources = [data.aws_sqs_queue.photo_events.arn]
  }

  statement {
    sid       = "DetectLabels"
    effect    = "Allow"
    actions   = ["rekognition:DetectLabels"]
    resources = ["*"]
  }

  statement {
    sid       = "ReadPhotosForRekognition"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${data.aws_s3_bucket.photos.arn}/${local.photo_object_prefix}*"]
  }

  statement {
    sid       = "WriteVerdicts"
    effect    = "Allow"
    actions   = ["dynamodb:PutItem"]
    resources = [data.aws_dynamodb_table.chore_results.arn]
  }
}


# =============================================================================
# 4. ATTACH PERMISSIONS TO THE ROLE
# =============================================================================

resource "aws_iam_role_policy" "say_when_checker" {
  provider = aws.east

  name   = "check-photos"
  role   = aws_iam_role.say_when_checker.id
  policy = data.aws_iam_policy_document.say_when_checker.json
}


# =============================================================================
# 5. POD IDENTITY ASSOCIATION
#
# Any pod in namespace say-when running as service account say-when-checker.
# =============================================================================

resource "aws_eks_pod_identity_association" "say_when_checker" {
  provider = aws.east

  cluster_name    = module.eks_east.cluster_name
  namespace       = local.say_when_namespace
  service_account = local.checker_service_account
  role_arn        = aws_iam_role.say_when_checker.arn

  depends_on = [
    aws_eks_addon.pod_identity_agent_east,
    aws_iam_role_policy.say_when_checker
  ]
}