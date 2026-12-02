# ============================================================
# AWS Load Balancer Controller (Fall #4)
#
# Turns the Envoy Gateway's LoadBalancer Service into an
# internet-facing NLB with the ACM certificate. Installed by
# Terraform (not Argo CD) because the chart needs the VPC ID,
# which changes on every rebuild.
#
# IAM policy: the official file for this exact controller release
# (policies/aws-load-balancer-controller-iam-policy.json).
#
# Sources:
# https://docs.aws.amazon.com/eks/latest/userguide/lbc-helm.html
# https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/
# https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html
# ============================================================

locals {
  lbc_namespace       = "kube-system"
  lbc_service_account = "aws-load-balancer-controller"
}

data "aws_iam_policy_document" "lbc_pod_identity_assume" {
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

resource "aws_iam_policy" "lbc" {
  provider = aws.east

  name        = "aws-load-balancer-controller-${local.eks_east_name}"
  description = "Official AWS Load Balancer Controller policy (pinned to the installed release)"
  policy      = file("${path.module}/policies/aws-load-balancer-controller-iam-policy.json")
}

resource "aws_iam_role" "lbc" {
  provider = aws.east

  name               = "aws-load-balancer-controller-pod-identity-role"
  assume_role_policy = data.aws_iam_policy_document.lbc_pod_identity_assume.json

  tags = {
    Name      = "aws-load-balancer-controller-pod-identity-role"
    ManagedBy = "Terraform"
  }
}

resource "aws_iam_role_policy_attachment" "lbc" {
  provider = aws.east

  role       = aws_iam_role.lbc.name
  policy_arn = aws_iam_policy.lbc.arn
}

resource "aws_eks_pod_identity_association" "lbc" {
  provider = aws.east

  cluster_name    = module.eks_east.cluster_name
  namespace       = local.lbc_namespace
  service_account = local.lbc_service_account
  role_arn        = aws_iam_role.lbc.arn

  depends_on = [
    aws_eks_addon.pod_identity_agent_east,
    aws_iam_role_policy_attachment.lbc
  ]
}

resource "helm_release" "aws_load_balancer_controller" {
  provider = helm.east

  name       = "aws-load-balancer-controller"
  namespace  = local.lbc_namespace
  repository = "https://aws.github.io/eks-charts"
  chart      = "aws-load-balancer-controller"
  version    = "3.7.0"
  timeout    = 600
  wait       = true

  values = [yamlencode({
    clusterName  = local.eks_east_name
    region       = var.regions.east
    vpcId        = module.vpc_east.vpc_id
    replicaCount = 1

    serviceAccount = {
      create = true
      name   = local.lbc_service_account
    }
  })]

  depends_on = [
    module.eks_east,
    aws_eks_pod_identity_association.lbc
  ]
}
