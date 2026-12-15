terraform {
  required_version = ">= 1.11.0"

  cloud {
    organization = "MyBlogJourney24"

    workspaces {
      name = "say_when_data"
    }
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}