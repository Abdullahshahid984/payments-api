# HTTPS certificate.
#
# Real account: set domain_name + route53_zone_id and we issue an ACM certificate
# validated through DNS, plus an alias record pointing the name at the ALB.
#
# No domain (demo, LocalStack, free tier): we generate a self-signed certificate
# and import it into ACM so the listener is still HTTPS with a real TLS policy.
# Clients must pass -k / skip verification. The private key lands in Terraform
# state for this demo path only. Never use the demo certificate for real traffic.

locals {
  use_real_cert = var.domain_name != null && var.route53_zone_id != null
}

# ---- real certificate ----
resource "aws_acm_certificate" "real" {
  count             = local.use_real_cert ? 1 : 0
  domain_name       = var.domain_name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "validation" {
  for_each = local.use_real_cert ? {
    for o in aws_acm_certificate.real[0].domain_validation_options : o.domain_name => {
      name   = o.resource_record_name
      type   = o.resource_record_type
      record = o.resource_record_value
    }
  } : {}

  zone_id         = var.route53_zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.record]
  ttl             = 60
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "real" {
  count                   = local.use_real_cert ? 1 : 0
  certificate_arn         = aws_acm_certificate.real[0].arn
  validation_record_fqdns = [for r in aws_route53_record.validation : r.fqdn]
}

resource "aws_route53_record" "alias" {
  count   = local.use_real_cert ? 1 : 0
  zone_id = var.route53_zone_id
  name    = var.domain_name
  type    = "A"

  alias {
    name                   = aws_lb.this.dns_name
    zone_id                = aws_lb.this.zone_id
    evaluate_target_health = true
  }
}

# ---- self-signed demo certificate ----
resource "tls_private_key" "demo" {
  count     = local.use_real_cert ? 0 : 1
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "demo" {
  count           = local.use_real_cert ? 0 : 1
  private_key_pem = tls_private_key.demo[0].private_key_pem

  subject {
    common_name  = "${var.name}.demo.invalid"
    organization = "payments-api demo (self-signed)"
  }

  dns_names             = ["${var.name}.demo.invalid"]
  validity_period_hours = 24 * 90
  allowed_uses          = ["key_encipherment", "digital_signature", "server_auth"]
}

resource "aws_acm_certificate" "demo" {
  count            = local.use_real_cert ? 0 : 1
  private_key      = tls_private_key.demo[0].private_key_pem
  certificate_body = tls_self_signed_cert.demo[0].cert_pem

  lifecycle {
    create_before_destroy = true
  }
}

locals {
  certificate_arn = local.use_real_cert ? aws_acm_certificate_validation.real[0].certificate_arn : aws_acm_certificate.demo[0].arn
}
