#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com
#
# date:   mar-2023
#
# usage:  DNS configuration for vps module
#------------------------------------------------------------------------------
data "aws_route53_zone" "root_domain" {
  name = var.root_domain
}

# -----------------------------------------------------------------------------
# services subdomain for hosting internal services (e.g. EKS cluster, RDS instance, etc.)
#
# example: services.smarter.sh
#
# One zone for the whole account: the kubernetes_ingress and
# kubernetes_cert_manager stacks of every cluster look it up by name, so a
# second zone with the same name would make those lookups ambiguous. The first
# cluster's vpc stack creates it; every other cluster's sets
# create_services_subdomain = false, and uses the same zone.
# -----------------------------------------------------------------------------
resource "aws_route53_zone" "services_subdomain" {
  count = var.create_services_subdomain ? 1 : 0

  name = var.services_subdomain
  tags = local.tags
}

resource "aws_route53_record" "services_subdomain_ns" {
  count = var.create_services_subdomain ? 1 : 0

  zone_id = data.aws_route53_zone.root_domain.zone_id
  name    = aws_route53_zone.services_subdomain[0].name
  type    = "NS"
  ttl     = "86400"
  records = aws_route53_zone.services_subdomain[0].name_servers
}

# These were single resources until create_services_subdomain made them optional.
moved {
  from = aws_route53_zone.services_subdomain
  to   = aws_route53_zone.services_subdomain[0]
}

moved {
  from = aws_route53_record.services_subdomain_ns
  to   = aws_route53_record.services_subdomain_ns[0]
}
