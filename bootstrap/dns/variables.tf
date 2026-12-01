variable "region" {
  description = "Region for the ACM certificate. Must match the NLB's region."
  type        = string
  default     = "us-east-1"
}

variable "zone_name" {
  description = "Subdomain delegated from WordPress.com DNS to Route 53."
  type        = string
  default     = "cleanup.im-your-huckleberry.com"
}
