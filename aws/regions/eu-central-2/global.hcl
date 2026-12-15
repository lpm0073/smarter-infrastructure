#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Dec-2026
#
# usage: the global parameters of the eu-central-2 region and its EKS cluster,
#        smarter-<region code>-<UNIQUE_ID>. Each folder beside stack/ is an
#        installation on the cluster, and each of its folders an environment:
#        console/prod is https://eu-central-2.console.smarter.sh, the region's
#        multi-tenant installation. A dedicated installation (a customer's own,
#        like ubc) can go here too, in a folder of its own, as in ca-central-1.
#
#        Every stack under aws/regions/eu-central-2 reads this file, the nearest
#        global.hcl, instead of aws/global.hcl, and an installation's
#        environments read its installation.hcl too. It takes the account's
#        values from aws/global.hcl (and so from .env), and replaces the
#        region's own. The installations' values (platform_subdomain,
#        platform_domain, ...) are in their installation.hcl, not here.
#------------------------------------------------------------------------------
locals {
  account = read_terragrunt_config("${get_repo_root()}/aws/global.hcl").locals

  ###############################################################################
  # This region
  ###############################################################################
  aws_region      = "eu-central-2"
  # A short code of the region: in the cluster's, the VPC's and the IAM names.
  platform_region = "euc2"
  region_code     = local.platform_region
  # eu-central-2 has the zones a, b and c.
  availability_zones = ["${local.aws_region}a", "${local.aws_region}b", "${local.aws_region}c"]

  # The cluster, its stacks and its Terraform state are named after the region,
  # not after an installation: smarter-euc2-<UNIQUE_ID>.
  shared_resource_identifier = local.platform_region
  cluster_name               = "${local.account.platform_name}-${local.platform_region}-${local.account.unique_id}"
  state_bucket               = "${local.account.aws_account_id}-terraform-tfstate-${local.platform_region}"

  # services.<root domain> belongs to the first cluster's vpc stack (aws/regions/ca-central-1/stack/vpc).
  create_services_subdomain = false

  tags = merge(
    local.account.tags,
    {
      "smarter/cluster_name"    = local.cluster_name
      "smarter/platform_region" = local.platform_region
    }
  )
  shared_resource_namespace = "${local.shared_resource_identifier}-${local.aws_region}-${local.shared_resource_identifier}"

  ###############################################################################
  # The account's, unchanged
  ###############################################################################
  iam_admin_user_arn  = local.account.iam_admin_user_arn
  aws_account_id      = local.account.aws_account_id
  aws_profile         = local.account.aws_profile
  root_domain         = local.account.root_domain
  mysql_root_username = local.account.mysql_root_username
  mysql_root_password = local.account.mysql_root_password
  docker_username     = local.account.docker_username
  docker_pat          = local.account.docker_pat
  unique_id           = local.account.unique_id
  cost_code           = local.account.cost_code
  uptime_alert_email  = local.account.uptime_alert_email
  platform_name       = local.account.platform_name
  mysql_host          = local.account.mysql_host
  mysql_port          = local.account.mysql_port
  logging_level       = local.account.logging_level
  services_subdomain  = local.account.services_subdomain
  console_subdomain   = local.account.console_subdomain
  console_domain      = local.account.console_domain
  state_key_prefix    = local.account.state_key_prefix
  state_key_renames   = local.account.state_key_renames
}
