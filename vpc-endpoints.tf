# =============================================================================
# VPC endpoints for the checker (Fall #6)
#
# The checker talks to three AWS services. Instead of opening the say-when
# NetworkPolicy to the whole internet, each service gets a door inside the
# VPC, and the pods' egress stays narrow.
#
#   SQS, Rekognition -> INTERFACE endpoints with private DNS. The normal
#                       hostnames (sqs.us-east-1.amazonaws.com, ...) resolve
#                       to private IPs in this VPC, so no code changes.
#   DynamoDB         -> GATEWAY endpoint (free). DynamoDB's interface
#                       endpoints don't support private DNS, so the SDK
#                       would need a per-endpoint URL that changes on every
#                       rebuild. The gateway keeps the normal hostname; the
#                       NetworkPolicy allows DynamoDB's prefix-list CIDRs
#                       (output below).
#
# Everything here lives in the cluster workspace, so it is destroyed with
# the cluster. Interface endpoints bill per hour per AZ only while they exist.
#
# Sources:
# https://docs.aws.amazon.com/vpc/latest/privatelink/create-interface-endpoint.html
# https://docs.aws.amazon.com/vpc/latest/privatelink/vpc-endpoints-ddb.html
# https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/privatelink-interface-endpoints.html
# =============================================================================

locals {
  interface_endpoint_services = ["sqs", "rekognition"]
}


# =============================================================================
# 1. SECURITY GROUP FOR THE INTERFACE ENDPOINTS
#
# Answers:
# "Who may connect to the endpoints' private IPs?"
#
# HTTPS from inside this VPC only (nodes and pods both get VPC IPs).
# No egress rules: endpoints only answer connections, they never start one.
# =============================================================================

resource "aws_security_group" "vpc_endpoints_east" {
  provider = aws.east

  name        = "${local.eks_east_name}-vpc-endpoints"
  description = "HTTPS from inside the VPC to interface endpoints"
  vpc_id      = module.vpc_east.vpc_id

  ingress {
    description = "HTTPS from the VPC"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.east_cidr]
  }

  tags = merge(
    local.tags,
    {
      Name = "${local.eks_east_name}-vpc-endpoints"
    }
  )
}


# =============================================================================
# 2. INTERFACE ENDPOINTS: SQS AND REKOGNITION
#
# One endpoint per service, an ENI in each public subnet (2 AZs).
# private_dns_enabled = true is what makes the normal AWS hostnames resolve
# to these private IPs for everything in the VPC.
# =============================================================================

resource "aws_vpc_endpoint" "interface_east" {
  provider = aws.east
  for_each = toset(local.interface_endpoint_services)

  vpc_id              = module.vpc_east.vpc_id
  service_name        = "com.amazonaws.${var.regions.east}.${each.key}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = module.vpc_east.public_subnets
  security_group_ids  = [aws_security_group.vpc_endpoints_east.id]
  private_dns_enabled = true

  tags = merge(
    local.tags,
    {
      Name = "${local.eks_east_name}-${each.key}-endpoint"
    }
  )
}


# =============================================================================
# 3. GATEWAY ENDPOINT: DYNAMODB
#
# Free, and added to the route table like the S3 endpoint (s3-endpoint.tf).
#
# Its policy is a second filter on top of IAM: through this endpoint, only
# this account's say-when-* tables can be reached, whatever a role allows.
# =============================================================================

data "aws_iam_policy_document" "dynamodb_endpoint_east" {
  provider = aws.east

  statement {
    sid     = "OnlySayWhenTables"
    effect  = "Allow"
    actions = ["dynamodb:*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    resources = [
      "arn:aws:dynamodb:${var.regions.east}:${data.aws_caller_identity.current.account_id}:table/say-when-*"
    ]
  }
}

resource "aws_vpc_endpoint" "dynamodb_east" {
  provider = aws.east

  vpc_id            = module.vpc_east.vpc_id
  service_name      = "com.amazonaws.${var.regions.east}.dynamodb"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = module.vpc_east.public_route_table_ids
  policy            = data.aws_iam_policy_document.dynamodb_endpoint_east.json

  tags = merge(
    local.tags,
    {
      Name = "${local.eks_east_name}-dynamodb-endpoint"
    }
  )
}

# The public CIDRs the gateway routes for DynamoDB. The say-when
# NetworkPolicy (gitops) allows exactly these on 443.
data "aws_ec2_managed_prefix_list" "dynamodb_east" {
  provider = aws.east
  id       = aws_vpc_endpoint.dynamodb_east.prefix_list_id
}