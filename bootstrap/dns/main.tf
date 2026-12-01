# Long-lived DNS + TLS for the Say When app (Fall #4).
# Applied once, like bootstrap/github-actions. Survives every cluster
# rebuild, so the NS delegation at WordPress.com and the certificate
# never change. ExternalDNS (in the cluster) writes the app's record
# into this zone each session.
#
# Sources:
# https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/dns-routing-traffic-for-subdomains.html
# https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html
# https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate_validation

resource "aws_route53_zone" "cleanup" {
  name    = var.zone_name
  comment = "Say When app; delegated from WordPress.com DNS"

  # Never delete the zone by accident: its name servers are typed into
  # WordPress.com, and a new zone would get different ones.
  force_destroy = false

  tags = {
    ManagedBy = "Terraform"
    App       = "say-when"
  }
}

# One certificate for the zone apex and any name under it
# (e.g. cleanup.im-your-huckleberry.com and grafana.cleanup...).
resource "aws_acm_certificate" "cleanup" {
  domain_name               = var.zone_name
  subject_alternative_names = ["*.${var.zone_name}"]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = {
    ManagedBy = "Terraform"
    App       = "say-when"
  }
}

# ACM proves we own the domain by asking for a specific CNAME.
# The apex and the wildcard ask for the SAME record, so allow_overwrite
# lets the second entry reuse the first instead of failing.
resource "aws_route53_record" "cert_validation" {
  for_each = {
    for dvo in aws_acm_certificate.cleanup.domain_validation_options :
    dvo.domain_name => {
      name   = dvo.resource_record_name
      type   = dvo.resource_record_type
      record = dvo.resource_record_value
    }
  }

  zone_id         = aws_route53_zone.cleanup.zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.record]
  ttl             = 300
  allow_overwrite = true
}

# Waits until ACM has issued the certificate. Only succeeds once the
# WordPress.com NS records are live (step 2).
resource "aws_acm_certificate_validation" "cleanup" {
  certificate_arn         = aws_acm_certificate.cleanup.arn
  validation_record_fqdns = [for r in aws_route53_record.cert_validation : r.fqdn]
}
