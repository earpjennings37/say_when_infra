# =============================================================================
# Supporting AWS account information
# =============================================================================

# Used to build account-specific SQS and DynamoDB ARNs.
data "aws_caller_identity" "current" {}


# =============================================================================
# 1. TRUST POLICY
#
# Answers:
# "Who is allowed to assume this role?"
#
# Only the say_when_data workspace in your HCP Terraform organization and
# project can assume the role.
# =============================================================================

data "aws_iam_policy_document" "data_workspace_trust" {
  statement {
    sid    = "AllowHcpTerraformDataWorkspace"
    effect = "Allow"

    actions = [
      "sts:AssumeRoleWithWebIdentity"
    ]

    principals {
      type = "Federated"

      identifiers = [
        aws_iam_openid_connect_provider.hcp_terraform.arn
      ]
    }

    # Confirm that the token was issued for AWS workload identity.
    condition {
      test     = "StringEquals"
      variable = "${var.hcp_hostname}:aud"

      values = [
        "aws.workload.identity"
      ]
    }

    # Confirm that the token belongs to the exact HCP Terraform workspace.
    condition {
      test     = "StringLike"
      variable = "${var.hcp_hostname}:sub"

      values = [
        "organization:${var.hcp_organization}:project:${var.hcp_project}:workspace:${var.hcp_data_workspace}:run_phase:*"
      ]
    }
  }
}


# =============================================================================
# 2. IAM ROLE
#
# Creates the role and installs the trust policy above.
#
# At this point, HCP Terraform can assume the role, but the role does not yet
# have permission to manage S3, SQS or DynamoDB.
# =============================================================================

resource "aws_iam_role" "data_workspace" {
  name        = "HCP-Terraform-say-when-data"
  description = "HCP Terraform OIDC role for the say_when_data workspace"

  assume_role_policy   = data.aws_iam_policy_document.data_workspace_trust.json
  max_session_duration = 3600

  tags = {
    Name      = "HCP-Terraform-say-when-data"
    ManagedBy = "Terraform"
    Purpose   = "HCP Terraform data workspace"
  }
}


# =============================================================================
# 3. PERMISSIONS POLICY
#
# Answers:
# "What can the role do after HCP Terraform assumes it?"
#
# The role can manage the project's S3 bucket *settings* (not the objects
# inside them), plus SQS queues and DynamoDB tables whose names begin with
# say-when-.
# =============================================================================

data "aws_iam_policy_document" "data_workspace_permissions" {
  statement {
    sid    = "ManageSayWhenS3"
    effect = "Allow"

    actions = [
      "s3:*"
    ]
    # Bucket-level only. The /* (object) ARN is left out on purpose so this
    # role can't read or delete uploaded photos.
    resources = [
      "arn:${data.aws_partition.current.partition}:s3:::say-when-*"
    ]
  }

  statement {
    sid    = "ManageSayWhenSqs"
    effect = "Allow"

    actions = [
      "sqs:*"
    ]

    resources = [
      "arn:${data.aws_partition.current.partition}:sqs:*:${data.aws_caller_identity.current.account_id}:say-when-*"
    ]
  }

  statement {
    sid    = "ManageSayWhenDynamoDb"
    effect = "Allow"

    actions = [
      "dynamodb:*"
    ]

    resources = [
      "arn:${data.aws_partition.current.partition}:dynamodb:*:${data.aws_caller_identity.current.account_id}:table/say-when-*",
      "arn:${data.aws_partition.current.partition}:dynamodb:*:${data.aws_caller_identity.current.account_id}:table/say-when-*/index/*"
    ]
  }
}


# =============================================================================
# 4. ATTACH PERMISSIONS TO THE ROLE
#
# Connects the permissions policy above to the IAM role.
#
# Terraform knows the role must exist first because this block references:
# aws_iam_role.data_workspace.id
# =============================================================================

resource "aws_iam_role_policy" "data_workspace_permissions" {
  name = "say-when-data-resources"
  role = aws_iam_role.data_workspace.id

  policy = data.aws_iam_policy_document.data_workspace_permissions.json
}