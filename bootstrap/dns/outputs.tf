output "name_servers" {
  description = "Add these as 4 NS records named 'cleanup' at WordPress.com DNS."
  value       = aws_route53_zone.cleanup.name_servers
}

output "zone_id" {
  description = "Hosted zone ID, used by ExternalDNS and IAM."
  value       = aws_route53_zone.cleanup.zone_id
}

output "certificate_arn" {
  description = "ACM certificate for the NLB's HTTPS listener."
  value       = aws_acm_certificate_validation.cleanup.certificate_arn
}
