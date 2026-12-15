#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date:   Dec-2026
#
# usage:  a Route53 hosted zone that several stacks delegate subdomains from,
#         and its delegation from its parent zone.
#
#         e.g. console.smarter.sh, the parent of every regional multi-tenant
#         installation: ca-central-1.console.smarter.sh,
#         us-east-2.console.smarter.sh, eu-central-2.console.smarter.sh. Each
#         installation's stack (../smarter/route53.tf, parent_zone_name)
#         creates its own zone and adds its NS record here.
#
#         Route53 is global, so this stack belongs to no region and no cluster.
#         Apply it before any installation that names it as its parent.
#------------------------------------------------------------------------------

data "aws_route53_zone" "parent" {
  name = var.parent_zone_name
}

resource "aws_route53_zone" "this" {
  name    = var.zone_name
  comment = var.comment
  tags    = var.tags
}

resource "aws_route53_record" "delegation" {
  zone_id = data.aws_route53_zone.parent.zone_id
  name    = aws_route53_zone.this.name
  type    = "NS"
  ttl     = "3600"
  records = aws_route53_zone.this.name_servers
}
