#------------------------------------------------------------------------------
# written by: Lawrence McDaniel
#             https://lawrencemcdaniel.com
#
# date: jan-2023
#
# usage: install Kubernetes Dashboard web app
#------------------------------------------------------------------------------
locals {
  # Automatically load stack-level variables
  stack_vars  = read_terragrunt_config(find_in_parent_folders("stack.hcl"))
  global_vars = read_terragrunt_config(find_in_parent_folders("global.hcl"))

  # Extract out common variables for reuse
  stack_name = local.stack_vars.locals.stack_name
  cluster_name    = local.global_vars.locals.cluster_name
  aws_region      = local.global_vars.locals.aws_region

  tags = merge(
    local.stack_vars.locals.tags,
    { Name = "${local.stack_name}-karpenter" }
  )
}

dependencies {
  paths = [
    "../vpc",
    "../kubernetes",
  ]
}

dependency "vpc" {
  config_path = "../vpc"

  # Configure mock outputs for the `validate` and `init` commands that are returned when there are no outputs available (e.g the
  # module hasn't been applied yet.
  mock_outputs_allowed_terraform_commands = ["init", "validate", "destroy"]
  mock_outputs = {
    vpc_id           = "fake-vpc-id"
    public_subnets   = ["fake-public-subnet-01", "fake-public-subnet-02"]
    private_subnets  = ["fake-private-subnet-01", "fake-private-subnet-02"]
    database_subnets = ["fake-database-subnet-01", "fake-database-subnet-02"]
  }

}

dependency "kubernetes" {
  config_path = "../kubernetes"

  # Configure mock outputs for the `validate` and `init` commands that are returned when there are no outputs available (e.g the
  # module hasn't been applied yet.
  mock_outputs_allowed_terraform_commands = ["init", "validate", "destroy"]
  # Merge these mocks into the real outputs when the kubernetes stack's state lacks one,
  # e.g. ecr_pull_through_cache before the stack that adds it is applied. Without this,
  # mocks are used only when the stack has no outputs at all, and init fails with
  # "This object does not have an attribute named ...". Real outputs win.
  mock_outputs_merge_strategy_with_state = "shallow"
  mock_outputs = {
    service_node_group_iam_role_name = "fake-karpenter-node-group-iam-role-name"
    service_node_group_iam_role_arn  = "fake-karpenter-node-group-iam-role-arn"
    oidc_provider_arn                = "fakse-oidc-provider-arn"
    ecr_pull_through_cache = {
      "docker-hub" = "fake-registry/docker-hub"
      "quay"       = "fake-registry/quay"
      "k8s"        = "fake-registry/k8s"
      "ecr-public" = "fake-registry/ecr-public"
    }
  }

}


# Terragrunt will copy the Terraform configurations specified by the source parameter, along with any files in the
# working directory, into a temporary folder, and execute your Terraform commands in that folder.
terraform {
  source = "../../../../terraform/kubernetes_descheduler"
  before_hook "before_init" {
    commands = ["init"]
    execute  = ["echo", "Initializing module in ${get_terragrunt_dir()}"]
  }
}

# Include all settings from the root terragrunt.hcl file
include {
  path = find_in_parent_folders()
}

# These are the variables we have to pass in to use the module specified in the terragrunt configuration above
inputs = {
  stack_name = local.stack_name
  cluster_name    = local.cluster_name
  aws_region      = local.aws_region
  tags            = local.tags
  ecr_pull_through_cache = dependency.kubernetes.outputs.ecr_pull_through_cache
}
