#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://www.linkedin.com/in/lawrencemcdaniel/
#
# date: Feb-2024
#
# usage: alpha.ubc.smarter.sh, the alpha environment of the dedicated
#        installation ubc (../installation.hcl), in the namespace
#        smarter-ubc-alpha.
#------------------------------------------------------------------------------
locals {
  global_vars       = read_terragrunt_config(find_in_parent_folders("global.hcl"))
  installation_vars = read_terragrunt_config(find_in_parent_folders("installation.hcl"))
  stack_vars        = read_terragrunt_config("../../stack/stack.hcl")
  environment       = "alpha"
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

# These are the variables we have to pass in to use the module specified in the terragrunt configuration above
inputs = merge(
  local.global_vars.locals,
  local.stack_vars.locals,
  local.installation_vars.locals.inputs,
  {
    platform_name    = local.global_vars.locals.platform_name
    environment      = local.environment
    environment_name = local.environment_name
  }
)
