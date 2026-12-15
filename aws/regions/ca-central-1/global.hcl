#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Dec-2026
#
# usage: the global parameters of the ca-central-1 region and its EKS cluster,
#        smarter-<PLATFORM_SUBDOMAIN>-ca-<UNIQUE_ID>, the first one. Each
#        folder beside stack/ is an installation on the cluster, and each of its
#        folders an environment:
#        - ubc/prod, ubc/alpha: ubc.smarter.sh and alpha.ubc.smarter.sh, a
#          dedicated installation
#        - console/prod: ca-central-1.console.smarter.sh, the multi-tenant one
#        - local: the AWS resources of local.smarter.sh, the developers'
#          docker-compose installation
#
#        Every stack under aws/regions/ca-central-1 reads this file, the
#        nearest global.hcl, and an installation's environments read its
#        installation.hcl too. This cluster's values are the ones that
#        aws/global.hcl derives from .env (PLATFORM_SUBDOMAIN, AWS_REGION), as
#        they were before the other regions existed, so that none of its
#        resources is renamed. It must define every local that aws/global.hcl
#        does: the stacks read them by name, and the environments pass all of
#        them to Terraform.
#------------------------------------------------------------------------------
locals {
  account = read_terragrunt_config("${get_repo_root()}/aws/global.hcl").locals

  ###############################################################################
  # This region: the account's defaults, unchanged
  ###############################################################################
  aws_region                 = local.account.aws_region
  platform_region            = local.account.platform_region
  # The region's short code, for the names of account-wide resources (IAM,
  # CloudFront) of an installation that is in several regions: console. ubc's
  # installation.hcl empties it, so that its resources keep their names.
  region_code                = "cac1"
  availability_zones         = local.account.availability_zones
  shared_resource_identifier = local.account.shared_resource_identifier
  cluster_name               = local.account.cluster_name
  state_bucket               = local.account.state_bucket
  create_services_subdomain  = local.account.create_services_subdomain
  platform_subdomain         = local.account.platform_subdomain
  platform_domain            = local.account.platform_domain
  platform_api_domain        = local.account.platform_api_domain
  tags                       = local.account.tags
  shared_resource_namespace  = local.account.shared_resource_namespace

  # This cluster's stacks were aws/stack/* and aws/environments/* until December
  # 2026, and their Terraform state is still keyed by those paths, e.g.
  # environments/prod/terraform.tfstate. aws/terragrunt.hcl takes this prefix
  # off the folder's path, then renames the folders that moved, so nothing had
  # to be moved in S3.
  state_key_prefix = "regions/ca-central-1/"
  state_key_renames = {
    "ubc/prod"  = "environments/prod"
    "ubc/alpha" = "environments/alpha"
    "local"     = "environments/local"
  }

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
}
