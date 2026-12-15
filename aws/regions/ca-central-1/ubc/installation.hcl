#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Dec-2026
#
# usage: a dedicated installation: one customer's own Smarter, at
#        <PLATFORM_SUBDOMAIN>.<ROOT_DOMAIN> (ubc.smarter.sh), in the namespaces
#        smarter-ubc-<environment>. Its environments, prod and alpha
#        (alpha.ubc.smarter.sh), are the folders beside this file, and read it
#        with find_in_parent_folders("installation.hcl").
#
#        A dedicated installation goes in whichever region is closest to its
#        customer. To add one, copy this folder into the region, named after
#        the customer's subdomain, and set subdomain below.
#------------------------------------------------------------------------------
locals {
  global_vars = read_terragrunt_config(find_in_parent_folders("global.hcl")).locals

  # The customer's subdomain of ROOT_DOMAIN. ubc's is .env's PLATFORM_SUBDOMAIN,
  # the account's first installation; another customer's is written here: "acme".
  subdomain = local.global_vars.platform_subdomain

  # The namespace of each environment is <namespace_base>-<environment>.
  namespace_base = "${local.global_vars.platform_name}-${local.subdomain}"

  # The module's inputs that every environment of this installation shares.
  inputs = {
    platform_subdomain  = local.subdomain
    platform_domain     = "${local.subdomain}.${local.global_vars.root_domain}"
    platform_api_domain = "api.${local.subdomain}.${local.global_vars.root_domain}"

    # No tags: ubc's resources have always had stack.hcl's empty tags (it is
    # merged after global.hcl), and a change would update every one of them.

    # The namespace is in this region only, so its IAM and CloudFront names
    # need no region code, and keep the names they have.
    region_code = ""
  }
}
