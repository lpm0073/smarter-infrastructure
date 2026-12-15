#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Dec-2026
#
# usage: the region's multi-tenant installation, named after the region as the
#        AWS console is: https://<aws region>.console.smarter.sh, in the
#        namespaces smarter-console-<environment>. Its environments, prod and
#        any other (alpha: alpha.<aws region>.console.smarter.sh), are the
#        folders beside this file, and read it with
#        find_in_parent_folders("installation.hcl").
#
#        This file is the same in every region: the region's values come from
#        its global.hcl. Apply aws/shared/console_dns first: each installation's
#        zone is delegated from console.smarter.sh.
#------------------------------------------------------------------------------
locals {
  global_vars = read_terragrunt_config(find_in_parent_folders("global.hcl")).locals

  console_subdomain = local.global_vars.console_subdomain
  platform_domain   = "${local.global_vars.aws_region}.${local.global_vars.console_domain}"

  # The namespace of each environment is <namespace_base>-<environment>.
  namespace_base = "${local.global_vars.platform_name}-${local.console_subdomain}"

  # The module's inputs that every environment of this installation shares.
  inputs = {
    platform_subdomain  = local.console_subdomain
    platform_domain     = local.platform_domain
    platform_api_domain = "api.${local.platform_domain}"
    parent_zone_name    = local.global_vars.console_domain

    # smarter-console-<environment> exists in every region, so its IAM,
    # CloudFront and uptime alarm names carry the region's code
    # (main.tf, global_resource_name): smarter-console-prod-use2.
    region_code = local.global_vars.region_code

    tags = merge(
      local.global_vars.tags,
      { "smarter/platform_subdomain" = local.console_subdomain }
    )
  }
}
