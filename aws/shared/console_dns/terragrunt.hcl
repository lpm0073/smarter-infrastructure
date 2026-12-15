#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Dec-2026
#
# usage: create console.<root domain> (console.smarter.sh), the parent zone of
#        every regional multi-tenant installation, <aws region>.console.<root
#        domain>, and delegate it from the root domain.
#
#        Route53 is global, so this stack belongs to no cluster. Its state is
#        kept with the first cluster's (aws/global.hcl). Apply it before any
#        console-prod environment, in any region.
#------------------------------------------------------------------------------
locals {
  global_vars = read_terragrunt_config(find_in_parent_folders("global.hcl"))
}

terraform {
  source = "../../terraform/route53"
}

# Include all settings from the root terragrunt.hcl file
include {
  path = find_in_parent_folders()
}

inputs = {
  zone_name        = local.global_vars.locals.console_domain
  parent_zone_name = local.global_vars.locals.root_domain
  comment          = "Smarter multi-tenant installations, one per AWS region"
  tags             = local.global_vars.locals.tags
}
