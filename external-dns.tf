# ============================================================
# ExternalDNS: AWS permissions only (Fall #4)
#
# ExternalDNS itself is installed by Argo CD (gitops repo). It reads
# the HTTPRoute's hostname and the Gateway's NLB address, and keeps
# the Route 53 record in the long-lived zone (bootstrap/dns) pointing
# at whatever NLB exists this session.
#
# It may change records ONLY in cleanup.im-your-huckleberry.com.
#
# Sources:
# https://kubernetes-sigs.github.io/external-dns/latest/docs/tutorials/aws/
# https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/access-control-managing-permissions.html
# ============================================================

locals {
  external_dns_namespace       = "external-dns"
  external_dns_service_account = "external-dns"
}

# The zone lives in bootstrap/dns (separate state): look it up, don't own it.
data "aws_route53_zone" "cleanup" {
  provider     = aws.east
  name         = "cleanup.im-your-huckleberry.com"
  private_zone = false
}

data "aws_iam_policy_document" "external_dns_pod_identity_assume" {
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

data "aws_iam_policy_document" "external_dns" {
  provider = aws.east

  statement {
    sid    = "ChangeRecordsInCleanupZoneOnly"
    effect = "Allow"
    actions = [
      "route53:ChangeResourceRecordSets",
      "route53:ListResourceRecordSets",
    ]
    resources = [data.aws_route53_zone.cleanup.arn]
  }

  # Discovery calls; AWS does not allow scoping these to one zone.
  statement {
    sid    = "DiscoverZones"
    effect = "Allow"
    actions = [
      "route53:ListHostedZones",
      "route53:ListTagsForResources",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role" "external_dns" {
  provider = aws.east

  name               = "external-dns-pod-identity-role"
  assume_role_policy = data.aws_iam_policy_document.external_dns_pod_identity_assume.json

  tags = {
    Name      = "external-dns-pod-identity-role"
    ManagedBy = "Terraform"
  }
}

resource "aws_iam_role_policy" "external_dns" {
  provider = aws.east

  name   = "route53-cleanup-zone"
  role   = aws_iam_role.external_dns.id
  policy = data.aws_iam_policy_document.external_dns.json
}

resource "aws_eks_pod_identity_association" "external_dns" {
  provider = aws.east

  cluster_name    = module.eks_east.cluster_name
  namespace       = local.external_dns_namespace
  service_account = local.external_dns_service_account
  role_arn        = aws_iam_role.external_dns.arn

  depends_on = [
    aws_eks_addon.pod_identity_agent_east,
    aws_iam_role_policy.external_dns
  ]
}
