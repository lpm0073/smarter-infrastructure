#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Feb-2024
#
# usage: create global parameters, exposed to all
#        Terragrunt modules in this repository.
#------------------------------------------------------------------------------
locals {

    ###############################################################################
    # AWS CLI parameters
    ###############################################################################
    iam_admin_user_arn         = get_env("IAM_ADMIN_USER_ARN", "SET-ME-IN-DOT-ENV")
    aws_account_id             = get_env("AWS_ACCOUNT_ID", "SET-ME-IN-DOT-ENV")
    aws_profile                = get_env("AWS_PROFILE", "default")
    aws_region                 = get_env("AWS_REGION", "ca-central-1")
    root_domain                = get_env("ROOT_DOMAIN", "smarter.sh")
    mysql_root_username        = get_env("MYSQL_ROOT_USERNAME", "SET-ME-IN-DOT-ENV")
    mysql_root_password        = get_env("MYSQL_ROOT_PASSWORD", "SET-ME-IN-DOT-ENV")
    # Docker Hub login for the ECR pull-through cache (kubernetes stack). Empty
    # defaults, so the kubernetes module's precondition catches a missing value.
    docker_username            = get_env("DOCKER_USERNAME", "")
    docker_pat                 = get_env("DOCKER_PAT", "")
    unique_id                  = get_env("UNIQUE_ID", "123456789012")
    cost_code                  = get_env("COST_CODE", "smarter")
    # Receives every environment's uptime alarms (aws/terraform/smarter/uptime.tf).
    # Empty: the alarms exist, but nobody is emailed.
    uptime_alert_email         = get_env("UPTIME_ALERT_EMAIL", "")

    platform_region            = "ca"
    platform_name              = "smarter"
    platform_subdomain         = get_env("PLATFORM_SUBDOMAIN", "platform")
    shared_resource_identifier = local.platform_subdomain
    platform_domain            = "${local.platform_subdomain}.${local.root_domain}"
    platform_api_domain        = "api.${local.platform_subdomain}.${local.root_domain}"
    mysql_host                 = "smarter-mariadb"
    mysql_port                 = "3306"
    cluster_name               = "${local.platform_name}-${local.shared_resource_identifier}-${local.platform_region}-${local.unique_id}"
    tags = {
      "smarter"                   = "true",
      "terraform"                 = "true",
      "smarter/contact"           = "Lawrence McDaniel - https://lawrencemcdaniel.com/"
      "smarter/cost_code"         = local.cost_code,
      "smarter/root_domain"       = local.root_domain
      "smarter/cluster_name"      = local.cluster_name
      "smarter/mysql_host"        = local.mysql_host
      "smarter/platform_subdomain" = local.platform_subdomain
      "smarter/platform_name"     = local.platform_name,
      "smarter/platform_region"   = local.platform_region,
      "smarter/unique_id"         = local.unique_id
    }

    ###############################################################################
    # CloudWatch logging parameters
    ###############################################################################
    logging_level = "INFO"

    shared_resource_namespace  = "${local.shared_resource_identifier}-${local.aws_region}-${local.shared_resource_identifier}"
    services_subdomain         = "services.${local.root_domain}"

    ###############################################################################
    # Regions
    #
    # This file describes the account. Its regional values are those of the first
    # cluster, in AWS_REGION. Every cluster has a folder of its own,
    # aws/regions/<aws region>/, whose global.hcl reads this file: the first
    # cluster's (ca-central-1) keeps these values, the others replace the values
    # below, and the region's own (aws_region, cluster_name, ...). Every stack
    # reads the global.hcl nearest to it; only aws/shared/* reads this one.
    ###############################################################################

    # A short code of the region, for the names of account-wide resources that the
    # same installation has in several regions (IAM, CloudFront). Empty here: the
    # first cluster's installations keep the names they have.
    region_code                = ""

    # The VPC's availability zones. ca-central-1 has no "c" zone.
    availability_zones         = ["${local.aws_region}a", "${local.aws_region}b", "${local.aws_region}d"]

    # services.<root domain> is one zone for the whole account, created by the first
    # cluster's vpc stack only (aws/terraform/vpc/route53.tf).
    create_services_subdomain  = true

    # The S3 bucket of this cluster's Terraform state (aws/terragrunt.hcl). Bucket
    # names are unique across all of AWS, so each region's is named for it.
    state_bucket               = "${local.aws_account_id}-terraform-tfstate-${local.shared_resource_identifier}"

    # What aws/terragrunt.hcl takes off a stack's folder to make its state's key.
    # Only aws/regions/ca-central-1 sets it, and state_key_renames, see its global.hcl.
    state_key_prefix           = ""
    state_key_renames          = {}

    ###############################################################################
    # Multi-tenant installations
    #
    # One per region, at <aws region>.console.<root domain>, e.g.
    # ca-central-1.console.smarter.sh, after the AWS console's own convention. The
    # aws/shared/console_dns stack creates console.<root domain>, and each
    # installation delegates its own zone from it.
    ###############################################################################
    console_subdomain          = "console"
    console_domain             = "${local.console_subdomain}.${local.root_domain}"
}

inputs = {
    aws_account_id             = local.aws_account_id
    aws_profile                = local.aws_profile
    aws_region                 = local.aws_region
    root_domain                = local.root_domain
    shared_resource_identifier = local.shared_resource_identifier
    cluster_name               = local.cluster_name
    mysql_root_username        = local.mysql_root_username
    mysql_root_password        = local.mysql_root_password
    mysql_host                 = local.mysql_host
    mysql_port                 = local.mysql_port
    platform_api_domain        = local.platform_api_domain
}
