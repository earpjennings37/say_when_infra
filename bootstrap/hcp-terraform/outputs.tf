output "hcp_oidc_provider_arn" {
  description = "ARN of the HCP Terraform OIDC identity provider"
  value       = aws_iam_openid_connect_provider.hcp_terraform.arn
}

output "hcp_terraform_role_arn" {
  description = "IAM role ARN used by the HCP Terraform workspace"
  value       = aws_iam_role.hcp_terraform.arn
}

output "hcp_subject_pattern" {
  description = "HCP workload identity subject allowed by the trust policy"

  value = join(":", [
    "organization",
    var.hcp_organization,
    "project",
    var.hcp_project,
    "workspace",
    var.hcp_workspace,
    "run_phase",
    "*"
  ])
}

output "hcp_terraform_data_role_arn" {
  description = "AWS role ARN used by the say_when_data HCP Terraform workspace"
  value       = aws_iam_role.data_workspace.arn
}

output "hcp_data_subject_pattern" {
  description = "HCP workload identity subject allowed by the data role trust policy"

  value = join(":", [
    "organization",
    var.hcp_organization,
    "project",
    var.hcp_project,
    "workspace",
    var.hcp_data_workspace,
    "run_phase",
    "*"
  ])
}