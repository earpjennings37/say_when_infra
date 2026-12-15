# Say When Infrastructure 🤠

Terraform for my AWS EKS + GitOps DevSecOps home lab.

This repo builds the AWS side of the lab: networking, the EKS cluster, IAM for the workloads, and Argo CD. Argo CD then points at [say_when_git_ops](https://github.com/earpjennings37/say_when_git_ops), which installs everything that runs *inside* the cluster.

| | |
| --- | --- |
| 📖 Blog walkthroughs and screenshots | [I'm Your Huckleberry](https://im-your-huckleberry.com/) |
| ☸️ What runs on the cluster | [say_when_git_ops](https://github.com/earpjennings37/say_when_git_ops) |
| 🧾 Commands from each blog post | [say_when_blog](https://github.com/earpjennings37/say_when_blog) |

> In theory it all sounded good. In practice, plenty of steps broke along the way before the downstream pieces worked. Poke around, steal what's useful, and read the blog for the war stories.

Some random quotes to read instead:

- "Iron" Mike Tyson: *"Everyone has a plan until they get punched in the face."*
- Leslie Chow, *The Hangover*: *"Whatchu talkin' bout, Willis!? Dah him!?"*
- Pennywise: *"Here, take... it..."*
- Doc Holliday: *"Say when. I'm your huckleberry."*

## Architecture

```mermaid
flowchart TD
    HCP["HCP Terraform<br/>(remote runs, OIDC creds)"] --> VPC["VPC<br/>public subnets, no NAT"]
    HCP --> EKS["Amazon EKS<br/>say-when-east"]
    HCP --> IAM["IAM<br/>IRSA + Pod Identity"]
    HCP --> S3["S3<br/>Thanos bucket + gateway endpoint"]
    HCP --> ECR["ECR<br/>Popeye ARM64 image"]
    HCP --> SM["Secrets Manager<br/>demo secret + app settings"]
    HCP --> KarpAWS["Karpenter AWS side<br/>SQS + EventBridge"]
    HCP --> LBC["AWS Load Balancer Controller<br/>(Helm, Pod Identity)"]
    HCP --> ArgoCD["Argo CD<br/>(Helm)"]

    EKS --> Nodes["ARM64 On-Demand<br/>system node group"]
    EKS --> Addons["Add-ons<br/>VPC CNI, EBS CSI, Pod Identity Agent"]
    IAM --> Addons
    IAM --> Workloads["Thanos, K8sGPT (Bedrock),<br/>External Secrets, Karpenter,<br/>Kyverno (ECR read), ExternalDNS"]
    LBC --> NLB["Internet-facing NLB<br/>(for the Envoy Gateway)"]
    ArgoCD --> GitOps["bootstrap-root app<br/>→ say_when_git_ops/bootstrap"]

    subgraph Bootstrap["One-time bootstraps (own state, survive rebuilds)"]
        BH["bootstrap/hcp-terraform<br/>OIDC role for HCP Terraform"]
        BG["bootstrap/github-actions<br/>OIDC role + say-when-app ECR repo"]
        BD["bootstrap/dns<br/>Route 53 zone + ACM cert"]
    end
    BH -.-> HCP
    BG -.-> AppECR["ECR<br/>say-when-app (signed images)"]
    BD -.-> NLB

    subgraph Data["say_when_data workspace (own state, survives rebuilds)"]
        DS3["S3 photos bucket<br/>private, 30-day expiry"] --> DSQS["SQS photo events<br/>+ DLQ"]
    end
    BH -.-> Data
```

**Who owns what:** Terraform owns the AWS resources, the first Argo CD install and the AWS Load Balancer Controller (its chart needs the VPC ID, which changes every rebuild). Everything else in the cluster (monitoring, security tools, Karpenter controller, External Secrets, ExternalDNS, Envoy Gateway, Rollouts) is owned by GitOps. The NLB itself is created by the Load Balancer Controller, so Terraform doesn't know about it (see [Destroy](#destroy)).

## What gets built

| Area | Details | File |
| --- | --- | --- |
| Networking | VPC in `us-east-1` across 2 AZs, public subnets only, internet gateway, **no NAT gateway** (saves money). Public subnets are tagged `kubernetes.io/role/elb` so the Load Balancer Controller can place the NLB there. | `vpc.tf` |
| EKS | `say-when-east`, public API endpoint, `API_AND_CONFIG_MAP` auth, admin access entry for your IAM Identity Center role | `eks.tf` |
| Nodes | Managed "system" node group on **ARM64 On-Demand** (`t4g.medium`, `c6g.large`, `c7g.large`), 2–3 nodes. On-Demand keeps CoreDNS, Argo CD and the Karpenter controller up when Spot is scarce. Karpenter still adds **Spot** nodes for workloads. Set `node_capacity_type = "SPOT"` to go back. | `eks.tf` |
| Networking add-on | VPC CNI with network policy enforcement and prefix delegation turned on | `eks.tf` |
| Storage | EBS CSI driver add-on with its own IRSA role | `ebs-csi.tf` |
| Autoscaling | Karpenter IAM (Pod Identity), Spot interruption queue, stable node instance profile. The controller itself comes from GitOps. | `karpenter.tf` |
| Secrets | Pod Identity Agent, a demo secret in Secrets Manager, and a read-only role for External Secrets Operator | `external-secrets.tf` |
| App settings | `say-when/app/settings` secret holding the app's admin token and the **link signing key** (HMAC key for signed, expiring chore links, added in Fall #4). Both are generated as an **ephemeral** value and written with `secret_string_wo`, so it never lands in state or plan output. External Secrets gets a separate policy to read only this secret. Every rebuild gets fresh values, so old chore links stop working. | `app-secrets.tf` |
| Load balancing | AWS Load Balancer Controller Helm chart `3.7.0` in `kube-system`, with its own Pod Identity role and the official IAM policy for that release. It turns the Envoy Gateway's `LoadBalancer` Service into an internet-facing NLB. | `lb-controller.tf`, `policies/aws-load-balancer-controller-iam-policy.json` |
| DNS records | Pod Identity role for ExternalDNS (installed by GitOps), allowed to change records **only** in the `cleanup.im-your-huckleberry.com` zone. It looks the zone up by name; it doesn't own it. | `external-dns.tf` |
| Image verification | IAM role + Pod Identity associations so Kyverno's admission and reports controllers can read the `say-when-app` ECR repo (images and Cosign signatures). Read-only, one repo. | `kyverno-ecr.tf` |
| Metrics storage | S3 bucket for Thanos, blocked from public access, plus an S3 gateway endpoint | `s3.tf`, `s3-endpoint.tf` |
| Metrics IAM | IRSA role so Thanos can read and write that bucket | `thanos-iam.tf`, `thanos-policy.tf` |
| AI | IRSA role that lets K8sGPT call Amazon Bedrock (`amazon.nova-lite-v1:0`) | `k8sgpt-iam.tf` |
| Images | ECR repo for a custom ARM64 Popeye image | `ecr-popeye.tf` |
| DNS + TLS | Route 53 hosted zone `cleanup.im-your-huckleberry.com` (delegated from the parent domain with 4 NS records) and a DNS-validated ACM certificate for it and `*.cleanup...`. Separate state, applied once, survives rebuilds. | `bootstrap/dns/` |
| Photo uploads | Private S3 bucket for chore photos (Block Public Access, SSE, HTTPS-only policy, CORS `POST` from the app's origin only, `photos/` expires after 30 days) and an SQS queue that gets an S3 `ObjectCreated` event per upload, with a dead-letter queue after 3 failed receives. Runs in its **own HCP workspace** (`say_when_data`) with a least-privilege role that can manage bucket settings but **can't read the photos**. Survives cluster rebuilds. | `data/` |
| App CI | GitHub Actions OIDC provider, a push role locked to `say_when_app` on `main`, and the `say-when-app` ECR repo (scan on push, untagged images expire after 14 days). Separate state, applied once. | `bootstrap/github-actions/` |
| GitOps | Argo CD Helm chart `10.18.2` (Argo CD v3.6.2) plus the `bootstrap-root` Application. The repo server gets a 1Gi memory limit, since it was OOMKilled rendering ~30 Helm charts. | `argocd.tf`, `bootstrap.tf`, `helm-charts/argocd/` |
| Optional west | A second VPC, cluster and Argo CD in another region, off by default (`enable_west = false`) | `vpc.tf`, `eks.tf`, `argocd.tf` |

## How workloads get AWS access

No static AWS keys anywhere. Pods get short-lived credentials one of two ways (GitHub Actions in `say_when_app` uses its own OIDC role from `bootstrap/github-actions`):

| Workload | Method | Can do |
| --- | --- | --- |
| EBS CSI controller | IRSA | Create and attach EBS volumes |
| Thanos / Prometheus sidecar | IRSA | Read/write the Thanos S3 bucket |
| K8sGPT | IRSA | Invoke one Bedrock model |
| External Secrets Operator | EKS Pod Identity | Read **only** the demo secret and `say-when/app/settings` |
| Kyverno (admission + reports controllers) | EKS Pod Identity | Read images and signatures in the `say-when-app` ECR repo |
| Karpenter controller | EKS Pod Identity | Launch/terminate nodes, read the interruption queue |
| AWS Load Balancer Controller | EKS Pod Identity | Create and manage the NLB, its target groups and security groups |
| ExternalDNS | EKS Pod Identity | Change records in the `cleanup.im-your-huckleberry.com` zone only |

## Repository structure

```text
.
├── bootstrap/hcp-terraform/   # One-time: OIDC provider + IAM role for HCP Terraform
├── bootstrap/github-actions/  # One-time: GitHub OIDC role + say-when-app ECR repo
├── bootstrap/dns/             # One-time: Route 53 zone + ACM certificate for the app
├── data/                      # Own HCP workspace (say_when_data): photo bucket + SQS queue/DLQ
├── policies/                  # Official AWS Load Balancer Controller IAM policy
├── helm-charts/argocd/        # Argo CD Helm values
├── images/popeye/             # Dockerfile for the ARM64 Popeye image
├── scripts/
│   ├── build-secure-popeye.sh # Build, push, SBOM and sign the Popeye image
│   └── verify-cluster.sh      # Quick health check after a deploy
├── .github/workflows/         # fmt, validate, TFLint and Trivy on every PR
├── providers.tf               # HCP Terraform backend + AWS/Helm/kubectl providers
├── variables.tf / locals.tf / data.tf / outputs.tf
├── vpc.tf  eks.tf  ebs-csi.tf  karpenter.tf
├── external-secrets.tf  app-secrets.tf  kyverno-ecr.tf  k8sgpt-iam.tf
├── lb-controller.tf  external-dns.tf
├── s3.tf  s3-endpoint.tf  thanos-iam.tf  thanos-policy.tf  policies.tf
├── ecr-popeye.tf
└── argocd.tf  helm.tf  bootstrap.tf
```

## Prerequisites

- An AWS account and an IAM Identity Center admin role (for `kubectl` access)
- An [HCP Terraform](https://app.terraform.io/) organization and workspace (this repo uses org `MyBlogJourney24`, workspace `say_when_infra`)
- Terraform `>= 1.11` (CI uses `1.14.5`), AWS CLI, `kubectl`, Helm, Git
- Docker (with buildx), Syft and Cosign, only if you build the Popeye image

```bash
aws sts get-caller-identity
```

## Deploy

### 1. One-time: let HCP Terraform into AWS

`bootstrap/hcp-terraform` creates an OIDC trust between HCP Terraform and AWS, so remote runs use short-lived credentials instead of access keys. Run it once with your own AWS credentials:

```bash
cd bootstrap/hcp-terraform
terraform init
terraform apply
terraform output hcp_terraform_role_arn
```

In the HCP workspace, set these **environment variables**:

| Variable | Value |
| --- | --- |
| `TFC_AWS_PROVIDER_AUTH` | `true` |
| `TFC_AWS_RUN_ROLE_ARN` | the `hcp_terraform_role_arn` output |

> ⚠️ The bootstrap role has `AdministratorAccess` to keep the lab simple. Narrow it before using this anywhere real.

### 1b. One-time: let `say_when_app` CI push images

`bootstrap/github-actions` creates the GitHub Actions OIDC provider, the `say-when-app` ECR repo and a push role that only `say_when_app` workflows on `main` can assume. It lives in its own state so the repo, its images and their signatures survive every cluster rebuild.

```bash
cd bootstrap/github-actions
terraform init
terraform apply
terraform output github_actions_role_arn   # set as the AWS_ROLE_ARN variable in say_when_app
```

The trust policy matches GitHub's **immutable-ID** subject claim (`repo:<owner>@<owner-id>/<repo>@<repo-id>:ref:refs/heads/main`), so a recreated account or repo with the same name can't inherit the role. If you fork this, set `github_repository`, `github_owner_id` and `github_repository_id`.

> Apply this **before** the main workspace: `kyverno-ecr.tf` looks the `say-when-app` repo up by name and the plan fails if it doesn't exist.

### 1c. One-time: DNS zone and HTTPS certificate

`bootstrap/dns` creates the `cleanup.im-your-huckleberry.com` hosted zone and an ACM certificate for it, validated through DNS. It has its own state so the zone's name servers and the certificate never change between rebuilds.

```bash
cd bootstrap/dns
terraform init
terraform apply
terraform output name_servers      # add these as 4 NS records named "cleanup" at the parent domain's DNS host
terraform output certificate_arn   # goes in the EnvoyProxy annotation in say_when_git_ops
```

The apply waits until the certificate is issued, which only happens once the NS delegation is in place. The zone has `force_destroy = false`, so it can't be deleted by accident.

> Apply this **before** the main workspace too: `external-dns.tf` looks the zone up by name.

### 1d. One-time: the data workspace

`data/` holds long-lived data (the photo bucket and its event queues) in a **second HCP workspace**, `say_when_data`, so a cluster destroy never touches it. It has its own AWS role, created by `bootstrap/hcp-terraform` alongside the main one. That role can only manage `say-when-*` S3 buckets (settings, not objects), SQS queues and DynamoDB tables, instead of `AdministratorAccess`.

```bash
cd bootstrap/hcp-terraform
terraform output hcp_terraform_data_role_arn
terraform output hcp_data_subject_pattern     # the only workspace allowed to assume it
```

Create the `say_when_data` workspace in the same project, connected to this repo, with **Terraform Working Directory** set to `data`. Then set:

| Variable | Kind | Value |
| --- | --- | --- |
| `TFC_AWS_PROVIDER_AUTH` | env | `true` |
| `TFC_AWS_RUN_ROLE_ARN` | env | the `hcp_terraform_data_role_arn` output |
| `photo_bucket_name` | terraform | globally unique, must start with `say-when-` |
| `allowed_cors_origins` | terraform (HCL) | `["https://cleanup.im-your-huckleberry.com"]` |

`data/terraform.tfvars.example` lists the optional overrides.

**Trigger patterns.** Both workspaces watch the same repo, so each one is set to run only when its own files change (**Settings → Version Control → "Only trigger runs when files in specified paths change"**):

| Workspace | Patterns |
| --- | --- |
| `say_when_infra` | `/*.tf`, `/.terraform.lock.hcl`, `/helm-charts/**/*`, `/policies/**/*` |
| `say_when_data` | `/data/**/*` |

README and `bootstrap/` changes trigger neither one.

### 2. Set the workspace variables

Set these as **Terraform variables** in the HCP workspace (or in a local `*.auto.tfvars` file, which git ignores):

| Variable | Required | Example |
| --- | --- | --- |
| `regions` | ✅ | `{ east = "us-east-1", west = "us-west-2" }` |
| `east_cidr` | ✅ | `"10.0.0.0/16"` (must contain the `10.0.1.0/24` and `10.0.2.0/24` subnets set in `vpc.tf`) |
| `west_cidr` | ✅ | `"10.1.0.0/16"` (must contain `10.1.1.0/24` and `10.1.2.0/24`) |
| `bucket_name` | ✅ | a globally unique name for the Thanos bucket |
| `eks_admin_principal_arn` | ✅ | `arn:aws:iam::<account>:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_AdministratorAccess_<id>` |
| `enable_west` | | `false` |
| `cluster_version` | | `"1.35"` (see the cost note below) |
| `node_instance_types` | | `["t4g.medium", "c6g.large", "c7g.large"]` |
| `node_min_size` / `node_desired_size` / `node_max_size` | | `2` / `3` / `3` |
| `node_capacity_type` | | `"ON_DEMAND"` (or `"SPOT"`) for the system node group |

### 3. Plan and apply

Runs happen in HCP Terraform. You can start them from the UI or from the CLI:

```bash
terraform login
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan
terraform apply
```

> 💸 This creates billable AWS resources. Read the plan first.

### 4. Connect to the cluster

```bash
aws eks update-kubeconfig --region us-east-1 --name say-when-east
./scripts/verify-cluster.sh
```

### 5. Check Argo CD

```bash
kubectl get applications -n argocd
```

Apps show `Progressing` for a few minutes while charts, volumes and pods come up. The Argo CD UI is ClusterIP only, so port-forward to it:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo
kubectl -n argocd port-forward svc/argocd-server 8080:80
# open http://localhost:8080 and log in as admin
```

### 6. Create the Grafana admin secret

The Grafana password isn't stored in Terraform or Git. Do this **after every full rebuild**, once the `monitoring` namespace exists:

```bash
kubectl wait --for=jsonpath='{.status.phase}'=Active \
  namespace/monitoring --timeout=300s

read -rsp 'Grafana admin password: ' GRAFANA_PASSWORD; echo

kubectl create secret generic grafana-admin-credentials \
  --namespace monitoring \
  --from-literal=admin-user=admin \
  --from-literal=admin-password="$GRAFANA_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -

unset GRAFANA_PASSWORD
```

## Outputs

| Output | What it's for |
| --- | --- |
| `cluster_name`, `cluster_endpoint`, `cluster_oidc_provider_arn` | Connecting to the cluster and wiring up IRSA |
| `k8sgpt_bedrock_role_arn` | Service account annotation for K8sGPT |
| `external_secrets_role_arn`, `demo_secrets_manager_secret_name` | External Secrets setup |
| `say_when_app_settings_secret_name` | The app settings secret that GitOps syncs into the `say-when` namespace |
| `karpenter_*` | Values for the Karpenter Helm chart and `EC2NodeClass` |
| `popeye_ecr_repository_url` | Where `build-secure-popeye.sh` pushes |
| `argocd_server_service`, `grafana_service` | In-cluster DNS names |

## Popeye image (optional)

The Popeye CronJob in GitOps runs a custom ARM64 image. `scripts/build-secure-popeye.sh` builds it from `images/popeye/Dockerfile` (Alpine, non-root user), pushes it to ECR, generates CycloneDX and SPDX SBOMs with Syft, and signs it with Cosign. ECR scans it on push.

```bash
export COSIGN_IDENTITY="<your signing identity>"   # optional; turns on strict signature verification
./scripts/build-secure-popeye.sh
```

SBOMs go to `artifacts/sbom/`, which git ignores.

## CI

`.github/workflows/terraform-validate.yaml` runs on every PR and every push to `main` that touches Terraform:

- `terraform fmt` and `terraform validate`
- **TFLint** with the AWS ruleset
- **Trivy** IaC scan for HIGH/CRITICAL issues. This one only reports; it doesn't fail the build.

## Cost

The lab is built to be cheap and disposable:

- ARM64 nodes: a small On-Demand system group, with Karpenter adding Spot for workloads; small volumes
- No NAT gateway (nodes sit in public subnets instead)
- S3 gateway endpoint (free) for Thanos traffic
- ClusterIP services only, no load balancers
- Short Prometheus retention, minimal replicas
- The demo and app settings secrets are deleted right away on destroy (`recovery_window_in_days = 0`)
- **Tear it all down between sessions**

What still costs money while it's up: the EKS control plane, EC2 nodes (On-Demand system group + Karpenter Spot), EBS volumes, S3, ECR, Secrets Manager, Bedrock calls and data transfer.

> ⚠️ **Kubernetes version:** EKS charges 6× the normal control-plane rate once a version leaves standard support, and AWS force-upgrades it when extended support ends. Keep `cluster_version` on a version in standard support (the default is `1.35`), and make sure the HCP workspace isn't overriding it with an older one. A running cluster can only move up **one minor version at a time**. Since this lab gets destroyed between sessions, the easy path is to bump the version and rebuild.

## Destroy

**Delete the NLB first.** It was created by the Load Balancer Controller, not Terraform. If `destroy` removes the controller before the NLB is gone, the NLB and its security groups are left behind and the VPC delete hangs. Remove the `say-when` Gateway's `LoadBalancer` Service through Argo CD (see the say_when_git_ops README), then check it's gone:

```bash
aws elbv2 describe-load-balancers --region us-east-1 \
  --query 'LoadBalancers[].{name:LoadBalancerName,state:State.Code}'
```

Then destroy:

```bash
terraform plan -destroy
terraform apply -destroy
```

Then make sure nothing pricey is left:

```bash
aws eks list-clusters --region us-east-1
aws ec2 describe-volumes --region us-east-1 \
  --filters Name=status,Values=available \
  --query 'Volumes[].{id:VolumeId,size:Size}'
```

Leftover EBS volumes from deleted PVCs, ECR images and S3 data can outlive the cluster. Clean them up if you don't need them.

`bootstrap/github-actions` and `bootstrap/dns` are **not** destroyed with the cluster, on purpose: the `say-when-app` images and signatures stay in ECR (untagged ones expire after 14 days), and the DNS zone and certificate stay put so the NS delegation keeps working. ExternalDNS (`policy: sync`) removes the app's record when the route goes away; if it's torn down first, the record may linger until the next rebuild overwrites it.

The `say_when_data` workspace isn't destroyed with the cluster either; photos expire on their own after 30 days. To remove it for good, empty the bucket first (it has `force_destroy = false`, and the data role can't delete objects), then queue a destroy plan in that workspace.

## Troubleshooting

**Argo CD Helm release fails with 401 / "provide credentials" during plan.** `data.tf` reads the EKS auth token using the cluster name as a plain string (`local.eks_east_name`), not `module.eks_east.cluster_name`. Referencing the module makes Terraform defer the read whenever the cluster has a pending change, so the Helm provider ends up with no token. Keep it a plain string.

## Security notes

- **State** lives in HCP Terraform, not in this repo. `.gitignore` blocks state, plans, tfvars and kubeconfigs.
- **Credentials:** HCP Terraform uses OIDC, and pods use IRSA or Pod Identity. No access keys are stored anywhere.
- **Trade-offs I made for cost:** the API endpoint is public, nodes have public IPs, and the HCP role has `AdministratorAccess`. Fine for a lab, not for prod.
- Before sharing changes, scan for secrets:

```bash
gitleaks git . --redact
git ls-files | grep -Ei '(\.tfstate|\.tfvars|\.tfplan|\.env|kubeconfig|\.pem$|\.key$|credentials)'
```

Account IDs, role ARNs and resource names are identifiers, not credentials, but you can swap them for placeholders in a public copy if you'd like.

## Local AI tooling

Kiro CLI and kubectl-ai run on my laptop, not in the cluster. K8sGPT is different: it runs in the cluster and calls Bedrock through the IRSA role above.

## Disclaimer

This is an educational home lab and portfolio project, tuned for experimenting cheaply, not for production uptime. Review security, networking, scaling, backups, secrets management and disaster recovery before reusing any of it for real.