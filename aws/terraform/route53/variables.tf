#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date:   Dec-2026
#
# usage:  variables of the route53 module
#------------------------------------------------------------------------------
variable "zone_name" {
  description = "the hosted zone to create, e.g. console.smarter.sh"
  type        = string
}

variable "parent_zone_name" {
  description = "the existing hosted zone that delegates zone_name, e.g. smarter.sh"
  type        = string
}

variable "comment" {
  description = "the hosted zone's comment, shown in the Route53 console"
  type        = string
  default     = "Managed by Terraform"
}

variable "tags" {
  description = "A map of tags to add to all resources"
  type        = map(string)
  default     = {}
}
