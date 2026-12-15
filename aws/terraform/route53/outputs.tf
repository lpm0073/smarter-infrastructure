#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date:   Dec-2026
#
# usage:  outputs of the route53 module
#------------------------------------------------------------------------------
output "zone_id" {
  description = "The zone ID of the hosted zone"
  value       = aws_route53_zone.this.zone_id
}

output "zone_name" {
  description = "The name of the hosted zone"
  value       = aws_route53_zone.this.name
}

output "name_servers" {
  description = "The name servers of the hosted zone"
  value       = aws_route53_zone.this.name_servers
}
