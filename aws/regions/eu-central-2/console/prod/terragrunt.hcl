#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Dec-2026
#
# usage: https://eu-central-2.console.smarter.sh, the prod environment of the region's
#        multi-tenant installation (../installation.hcl), in the namespace
#        smarter-console-prod. It also installs this cluster's cluster-wide
#        add-ons, for every installation on it.
#------------------------------------------------------------------------------
locals {
  global_vars       = read_terragrunt_config(find_in_parent_folders("global.hcl"))
  installation_vars = read_terragrunt_config(find_in_parent_folders("installation.hcl"))
  stack_vars        = read_terragrunt_config("../../stack/stack.hcl")
  environment       = "prod"
  environment_name  = "${local.installation_vars.locals.namespace_base}-${local.environment}"
}

terraform {
  source = "../../../../terraform/smarter"
}

# Include all settings from the root terragrunt.hcl file
include {
  path = find_in_parent_folders()
}

inputs = merge(
  local.global_vars.locals,
  local.stack_vars.locals,
  local.installation_vars.locals.inputs,
  {
    platform_name    = local.global_vars.locals.platform_name
    environment      = local.environment
    environment_name = local.environment_name

    # metrics-server and KEDA exist once per cluster, and this environment
    # installs them for every installation on it.
    install_metrics_server = true
    install_keda           = true

    # One ON_DEMAND node for MariaDB, Redis and Loki (node-group-stateful.tf).
    # Another installation's environments on this cluster use it too.
    stateful_node_group_enabled           = true
    stateful_node_group_availability_zone = "${local.global_vars.locals.aws_region}b"

    enable_network_policies = local.stack_vars.locals.enable_enhanced_security
  }
)
