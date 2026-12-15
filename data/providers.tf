provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "say-when"
      Environment = var.environment
      ManagedBy   = "Terraform"
      Workspace   = "say_when_data"
      Blog        = "Blog-5"
    }
  }
}

data "aws_partition" "current" {}

data "aws_caller_identity" "current" {}