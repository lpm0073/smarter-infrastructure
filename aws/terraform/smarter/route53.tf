#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date:       July-2023
#
# usage:      Smarter app infrastructure - Terraform configuration
#             for AWS Route53 DNS zones and DNS records
#------------------------------------------------------------------------------
locals {
  traefik_lb_hostname = data.kubernetes_service_v1.traefik.status[0].load_balancer[0].ingress[0].hostname

  traefik_lb_name = split("-", local.traefik_lb_hostname)[0]
}

# -----------------------------------------------------------------------------
# From Kubernetes shared infrastructure, managed by openedx_devops repo
# -----------------------------------------------------------------------------
data "kubernetes_service_v1" "traefik" {
  metadata {
    name      = "traefik"
    namespace = "traefik"
  }
}

# -----------------------------------------------------------------------------
# The zone that delegates the environment's domain: the root domain, smarter.sh,
# which is created manually in the AWS Route53 console, or var.parent_zone_name,
# e.g. console.smarter.sh for ca-central-1.console.smarter.sh, which the
# aws/shared/console_dns stack creates.
# -----------------------------------------------------------------------------
data "aws_route53_zone" "parent_zone" {
  name = local.parent_zone_name
}

# -----------------------------------------------------------------------------
# marketing site DNS A record
# -----------------------------------------------------------------------------
data "aws_route53_zone" "marketing_site" {
  name = local.environment_marketing_domain
}

# -----------------------------------------------------------------------------
# environment Domain: alpha.platform.smarter.sh, beta.platform.smarter.sh, etc.
# -----------------------------------------------------------------------------
resource "aws_route53_zone" "environment_platform_domain" {
  name = local.environment_platform_domain
  tags = local.tags
}

resource "aws_route53_record" "environment_platform_domain_ns" {
  zone_id = data.aws_route53_zone.parent_zone.zone_id
  name    = local.environment_platform_domain
  type    = "NS"
  ttl     = "3600"
  records = aws_route53_zone.environment_platform_domain.name_servers
}

data "aws_lb" "traefik" {
  name = local.traefik_lb_name
}
# The local environment's A records (local.<root domain> and its api host) are
# not managed here: they alias a CloudFront distribution for local testing,
# which isn't managed in this repository, on purpose. Smarter's
# verify_dns_configuration leaves them as they are. Managing them here would
# point them at Traefik.
resource "aws_route53_record" "environment_platform_domain" {
  count = local.is_local_environment ? 0 : 1

  zone_id = aws_route53_zone.environment_platform_domain.zone_id
  name    = local.environment_platform_domain
  type    = "A"
  alias {
    name                   = var.edge_waf_enabled ? aws_cloudfront_distribution.edge[0].domain_name : data.aws_lb.traefik.dns_name
    zone_id                = var.edge_waf_enabled ? aws_cloudfront_distribution.edge[0].hosted_zone_id : data.aws_lb.traefik.zone_id
    evaluate_target_health = !var.edge_waf_enabled
  }
}

# CloudFront serves IPv6 too, when it fronts the host (edge-waf.tf).
resource "aws_route53_record" "environment_platform_domain_ipv6" {
  count = local.is_local_environment ? 0 : local.edge_waf_count

  zone_id = aws_route53_zone.environment_platform_domain.zone_id
  name    = local.environment_platform_domain
  type    = "AAAA"
  alias {
    name                   = aws_cloudfront_distribution.edge[0].domain_name
    zone_id                = aws_cloudfront_distribution.edge[0].hosted_zone_id
    evaluate_target_health = false
  }
}

# The load balancer, when CloudFront fronts the host: Smarter copies this record
# to the hosts that CloudFront doesn't serve, e.g. each deployed LLMClient's
# (DNSService.get_origin_a_record).
resource "aws_route53_record" "environment_platform_domain_origin" {
  count = local.is_local_environment ? 0 : local.edge_waf_count

  zone_id = aws_route53_zone.environment_platform_domain.zone_id
  name    = "origin.${local.environment_platform_domain}"
  type    = "A"
  alias {
    name                   = data.aws_lb.traefik.dns_name
    zone_id                = data.aws_lb.traefik.zone_id
    evaluate_target_health = true
  }
}

# -----------------------------------------------------------------------------
# environment Api Domain: api.smarter.sh, alpha.api.smarter.sh, beta.api.smarter.sh, etc.
# -----------------------------------------------------------------------------
resource "aws_route53_zone" "environment_api_domain" {
  name = local.environment_api_domain
  tags = local.tags
}

resource "aws_route53_record" "environment_api_domain_ns_parent" {
  zone_id = aws_route53_zone.environment_platform_domain.zone_id
  name    = local.environment_api_domain
  type    = "NS"
  ttl     = "3600"
  records = aws_route53_zone.environment_api_domain.name_servers
}

# Not in the local environment, see environment_platform_domain above.
resource "aws_route53_record" "environment_api_domain" {
  count = local.is_local_environment ? 0 : 1

  zone_id = aws_route53_zone.environment_api_domain.zone_id
  name    = local.environment_api_domain
  type    = "A"
  alias {
    name                   = var.edge_waf_enabled ? aws_cloudfront_distribution.edge[0].domain_name : data.aws_lb.traefik.dns_name
    zone_id                = var.edge_waf_enabled ? aws_cloudfront_distribution.edge[0].hosted_zone_id : data.aws_lb.traefik.zone_id
    evaluate_target_health = !var.edge_waf_enabled
  }
}

# CloudFront serves IPv6 too, when it fronts the host (edge-waf.tf).
resource "aws_route53_record" "environment_api_domain_ipv6" {
  count = local.is_local_environment ? 0 : local.edge_waf_count

  zone_id = aws_route53_zone.environment_api_domain.zone_id
  name    = local.environment_api_domain
  type    = "AAAA"
  alias {
    name                   = aws_cloudfront_distribution.edge[0].domain_name
    zone_id                = aws_cloudfront_distribution.edge[0].hosted_zone_id
    evaluate_target_health = false
  }
}

# The load balancer, when CloudFront fronts the host: Smarter copies this record
# to the hosts that CloudFront doesn't serve, e.g. each deployed LLMClient's
# (DNSService.get_origin_a_record).
resource "aws_route53_record" "environment_api_domain_origin" {
  count = local.is_local_environment ? 0 : local.edge_waf_count

  zone_id = aws_route53_zone.environment_api_domain.zone_id
  name    = "origin.${local.environment_api_domain}"
  type    = "A"
  alias {
    name                   = data.aws_lb.traefik.dns_name
    zone_id                = data.aws_lb.traefik.zone_id
    evaluate_target_health = true
  }
}


# -----------------------------------------------------------------------------
# AWS SES domain identity verification records
# -----------------------------------------------------------------------------
resource "aws_route53_record" "aws_ses_domain_identity" {
  zone_id = aws_route53_zone.environment_platform_domain.zone_id
  name    = "_amazonses.${local.environment_platform_domain}"
  type    = "TXT"
  ttl     = "600"
  records = [aws_ses_domain_identity.environment_platform_domain.verification_token]
}

resource "aws_route53_record" "environment_platform_domain_amazonses_dkim_record" {
  count   = 3
  zone_id = aws_route53_zone.environment_platform_domain.zone_id
  name    = "${aws_ses_domain_dkim.environment_platform_domain.dkim_tokens[count.index]}._domainkey"
  type    = "CNAME"
  ttl     = "600"
  records = ["${aws_ses_domain_dkim.environment_platform_domain.dkim_tokens[count.index]}.dkim.amazonses.com"]
}

resource "aws_route53_record" "environment_platform_domain_amazonses_dmarc_record" {
  zone_id = aws_route53_zone.environment_platform_domain.zone_id
  name    = "_dmarc.${local.environment_platform_domain}"
  type    = "TXT"
  ttl     = "600"
  records = ["v=DMARC1;p=quarantine;rua=mailto:my_dmarc_report@${var.root_domain}"]
}
