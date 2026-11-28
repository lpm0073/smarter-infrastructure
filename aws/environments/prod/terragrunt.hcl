#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://www.linkedin.com/in/lawrencemcdaniel/
#
# date: Feb-2024
#
# usage: create a new smarter environment
#------------------------------------------------------------------------------
locals {
  global_vars   = read_terragrunt_config(find_in_parent_folders("global.hcl"))
  stack_vars    = read_terragrunt_config("../../stack/stack.hcl")
  environment   = "prod"
  environment_name = "${local.global_vars.locals.platform_name}-${local.global_vars.locals.shared_resource_identifier}-${local.environment}"
  platform_name = local.global_vars.locals.platform_name
}

# Terragrunt will copy the Terraform configurations specified by the source parameter, along with any files in the
# working directory, into a temporary folder, and execute your Terraform commands in that folder.

terraform {
  source = "../../terraform/smarter"
}

# Include all settings from the root terragrunt.hcl file
include {
  path = find_in_parent_folders()
}

# These are the variables we have to pass in to use the module specified in the terragrunt configuration above
inputs = merge(
  local.global_vars.locals,
  local.stack_vars.locals,
  {
    platform_name         = local.platform_name
    environment           = local.environment
    environment_name      = local.environment_name

    # metrics-server is cluster-wide; prod installs it for every environment
    install_metrics_server = true

    # KEDA is cluster-wide too; prod installs it for every environment (smarter #1097)
    install_keda = true

    # One ON_DEMAND node for MariaDB, Redis and Loki, which spot reclaims kept
    # taking down (node-group-stateful.tf). Prod's MariaDB volume is in the "b"
    # zone; Redis's and Loki's are recreated there.
    stateful_node_group_enabled           = true
    stateful_node_group_availability_zone = "${local.global_vars.locals.aws_region}b"
  }
)
