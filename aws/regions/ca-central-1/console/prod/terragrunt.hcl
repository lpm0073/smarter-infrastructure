#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com/
#
# date: Dec-2026
#
# usage: https://ca-central-1.console.smarter.sh, the prod environment of the
#        region's multi-tenant installation (../installation.hcl), in the
#        namespace smarter-console-prod, on the same cluster as ubc.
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

    # metrics-server and KEDA exist once per cluster, and ubc/prod installs them
    # for this one. This environment has no stateful node group of its own: the
    # chart's MariaDB, Redis and Loki prefer ubc's stateful node
    # (smarter.sh/node-pool=stateful), and run on the cluster's spot nodes when it
    # has no room. To give them an on-demand node of their own, set
    # stateful_node_group_enabled and stateful_node_group_availability_zone.
    install_metrics_server      = false
    install_keda                = false
    stateful_node_group_enabled = false

    enable_network_policies = local.stack_vars.locals.enable_enhanced_security
  }
)
