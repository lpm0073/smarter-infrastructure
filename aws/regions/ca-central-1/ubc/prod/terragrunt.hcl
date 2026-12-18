#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://www.linkedin.com/in/lawrencemcdaniel/
#
# date: Feb-2024
#
# usage: ubc.smarter.sh, the prod environment of the dedicated installation ubc
#        (../installation.hcl), in the namespace smarter-ubc-prod. It also
#        installs this cluster's cluster-wide add-ons, for every installation on
#        it.
#------------------------------------------------------------------------------
locals {
  global_vars       = read_terragrunt_config(find_in_parent_folders("global.hcl"))
  installation_vars = read_terragrunt_config(find_in_parent_folders("installation.hcl"))
  stack_vars        = read_terragrunt_config("../../stack/stack.hcl")
  environment       = "prod"
  environment_name  = "${local.installation_vars.locals.namespace_base}-${local.environment}"
}

# Terragrunt will copy the Terraform configurations specified by the source parameter, along with any files in the
# working directory, into a temporary folder, and execute your Terraform commands in that folder.

terraform {
  source = "../../../../terraform/smarter"
}

# Include all settings from the root terragrunt.hcl file
include {
  path = find_in_parent_folders()
}

# Adopts the network policies that the kubernetes stack created for this
# namespace, now that this module owns them (network-policy-imports.tftpl).
generate "network_policy_imports" {
  path      = "imports.tf"
  if_exists = "overwrite_terragrunt"
  contents  = file("network-policy-imports.tftpl")
}

# These are the variables we have to pass in to use the module specified in the terragrunt configuration above
inputs = merge(
  local.global_vars.locals,
  local.stack_vars.locals,
  local.installation_vars.locals.inputs,
  {
    platform_name    = local.global_vars.locals.platform_name
    environment      = local.environment
    environment_name = local.environment_name

    # metrics-server is cluster-wide; this environment installs it for every installation on the cluster
    install_metrics_server = true

    # KEDA is cluster-wide too; this environment installs it for every installation on the cluster (smarter #1097)
    install_keda = true

    # One ON_DEMAND node for MariaDB, Redis and Loki, which spot reclaims kept
    # taking down (node-group-stateful.tf). Prod's MariaDB volume is in the "b"
    # zone; Redis's and Loki's are recreated there.
    stateful_node_group_enabled           = true
    stateful_node_group_availability_zone = "${local.global_vars.locals.aws_region}b"

    # The namespace's network policies (network_policy.tf), which the kubernetes
    # stack created until December 2026, under the same condition. The generate
    # block above adopts the ones that stack created.
    enable_network_policies = local.stack_vars.locals.enable_enhanced_security

    # The egress proxy is the platform's pods' only way to the internet (network_policy.tf,
    # smarter ADR-038). Deploy the Smarter release that tests SqlConnections in the tool
    # worker first: before it, the app itself connects to their databases.
    close_direct_egress = true

    # CloudFront and AWS WAF in front of the platform and api hosts (edge-waf.tf,
    # smarter#1301), counting matches until their log has been reviewed.
    edge_waf_enabled = true
    edge_waf_mode    = "count"
  }
)
