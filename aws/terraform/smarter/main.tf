#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date:       July-2023
#
# usage:      Smarter app infrastructure - set environment variables and tags
#             for this environment.
#------------------------------------------------------------------------------

locals {
  platform_name                = var.platform_name
  environment                  = var.environment
  environment_namespace        = lower("${var.environment_name}")
  environment_marketing_domain = var.root_domain

  environment_prefix = (var.environment == "prod" && var.platform_subdomain != "local") ? "" : (var.platform_subdomain != "local" ? "${var.environment}." : "${var.platform_subdomain}.")


  environment_platform_domain = var.platform_subdomain != "local" ? "${local.environment_prefix}${var.platform_domain}" : var.platform_domain
  # alpha.platform.example.com

  environment_api_domain = var.platform_subdomain != "local" ? "${local.environment_prefix}${var.platform_api_domain}" : var.platform_api_domain
  #  alpha.api.platform.example.com


  mysql_database = substr(replace(var.environment_name, "-", "_"), -64, -1)
  mysql_username = local.mysql_database

  # The names of the environment's AWS resources whose names are unique in the
  # whole account rather than in a region: IAM users, roles and policies, the
  # CloudFront response headers policy, and the uptime alarms in us-east-1. An
  # installation whose namespace exists in several regions (smarter-console-prod
  # in ca-central-1, us-east-2 and eu-central-2) adds var.region_code to them,
  # e.g. smarter-console-prod-use2. Others keep the namespace alone.
  global_resource_name = var.region_code == "" ? local.environment_namespace : "${local.environment_namespace}-${var.region_code}"

  # The hosted zone that delegates environment_platform_domain (route53.tf).
  parent_zone_name = var.parent_zone_name == "" ? var.root_domain : var.parent_zone_name

  # S3 bucket names are unique across all of AWS, so the bucket is named after the
  # environment's whole platform domain, which includes the region of a regional
  # installation: alpha.platform.example.com, ca-central-1.console.example.com.
  s3_bucket_name = var.platform_subdomain != "local" ? local.environment_platform_domain : "${local.environment_prefix}${var.root_domain}"
  # alpha.platform.example.com or local.example.com
  s3_backup_bucket_name = "backups.${local.s3_bucket_name}"
  # backups.alpha.platform.example.com: private, see s3.tf
  s3_exports_bucket_name = "exports.${local.s3_bucket_name}"
  # exports.alpha.platform.example.com: private, users' data exports, see s3.tf

  tags = merge(
    var.tags,
    {
      "smarter/environment"                  = local.environment
      "smarter/environment_name"             = var.environment_name
      "smarter/environment_namespace"        = local.environment_namespace
      "smarter/environment_platform_domain"  = local.environment_platform_domain
      "smarter/environment_api_domain"       = local.environment_api_domain
      "smarter/environment_marketing_domain" = local.environment_marketing_domain
    }
  )

}
